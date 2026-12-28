#!/usr/bin/env bash

# Synopsis:
# Build the program in a folder once, so bin/run-program.sh can run it any number of times.

# Arguments:
# $1: path to the folder that holds the program, with main.cr as its entry file

# Output:
# The compiler's output, error output and exit code.
# The built program is left in the folder as `program`. If a traced copy of
# main.cr builds, `program` is the traced build, which sends @line_started and
# @variable_changed events (see program/instrument.cr).

# Example:
# ./bin/build-program.sh path/to/program/folder/

if [ -z "$1" ]; then
    echo "usage: ./bin/build-program.sh path/to/program/folder/" >&2
    exit 1
fi

if [ -n "${INTEROP_CALLS:-}" ]; then
    printf '@launched\ttests.results_per_test\ttests.task_ids\tprograms.stdout\tprograms.executed_lines\n' > "${INTEROP_CALLS}"
fi

runner_dir=$(dirname "$(dirname "$(realpath "${BASH_SOURCE[0]}")")")

cd "$1" || exit 1

# Crystal keeps the object files of each program it compiles in a folder of
# CRYSTAL_CACHE_DIR named after the path of the program's entry file, and
# reuses the ones that haven't changed. A program in a new folder would start
# with nothing, and LLVM would compile the whole standard library for it. So a
# new program starts with a copy of the object files that bin/warm-up.sh made
# at image build.
# $1: the entry file, relative to the program's folder
warm_cache() {
    local cache_dir="${CRYSTAL_CACHE_DIR:-${HOME}/.cache/crystal}"
    local entry
    entry=$(echo "$1" | sed -e 's|/|-|g')
    local warm_dir="${cache_dir}/opt-test-runner-program-warm-up-${entry}"
    local program_dir
    program_dir="${cache_dir}/$(pwd -P | sed -e 's|^/||' -e 's|/|-|g')-${entry}"
    if [ -d "${warm_dir}" ] && [ ! -d "${program_dir}" ]; then
        cp -r "${warm_dir}" "${program_dir}" 2> /dev/null
    fi
}

# The compiler reads program/lib/worlds_prelude.cr in place of the standard
# prelude, so the runner's own files are part of the program.
export CRYSTAL_PATH="${runner_dir}/program/lib:$(crystal env CRYSTAL_PATH)"

# The instrumenter is built at image build. A checkout used outside the image
# builds it the first time it is needed.
instrument="${runner_dir}/bin/instrument"
if [ ! -x "${instrument}" ]; then
    crystal build "${runner_dir}/program/instrument.cr" -o "${instrument}" > /dev/null 2>&1
fi

# Build a copy of main.cr with calls to the line tracer added. Its compile
# errors stay out of the output, because they could describe the added calls.
# If the copy doesn't build, the plain program is built below, and
# bin/run-program.sh doesn't announce executed lines.
trace_dir=.worlds-trace
rm -rf "${trace_dir}"
mkdir "${trace_dir}" || exit 1
for file in *.cr; do
    [ "${file}" = main.cr ] || cp "${file}" "${trace_dir}/"
done
if "${instrument}" main.cr > "${trace_dir}/main.cr" 2> "${trace_dir}/errors" \
    && warm_cache "${trace_dir}/main.cr" \
    && crystal build "${trace_dir}/main.cr" -o "${trace_dir}/program" --no-color --prelude worlds_prelude >> "${trace_dir}/errors" 2>&1; then
    mv "${trace_dir}/program" program
    touch "${trace_dir}/built"
    exit 0
fi

warm_cache main.cr
exec crystal build main.cr -o program --no-color --prelude worlds_prelude

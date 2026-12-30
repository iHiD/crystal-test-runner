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
# If the program doesn't compile, the build also sends @error_raised on the
# calls pipe, with the compiler's error.
# Its prints also send @stdout_written on the calls pipe (see
# program/lib/worlds/stdout.cr).

# Example:
# ./bin/build-program.sh path/to/program/folder/

if [ -z "$1" ]; then
    echo "usage: ./bin/build-program.sh path/to/program/folder/" >&2
    exit 1
fi

if [ -n "${INTEROP_CALLS:-}" ]; then
    printf '@launched\ttests.results_per_test\ttests.task_ids\tprograms.stdout\tprograms.executed_lines\tprograms.structured_errors\tprograms.stdout_per_line\n' > "${INTEROP_CALLS}"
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
output=$(crystal build main.cr -o program --no-color --prelude worlds_prelude 2>&1)
status=$?
[ -n "${output}" ] && printf '%s\n' "${output}"
if [ "${status}" -eq 0 ] || [ -z "${INTEROP_CALLS:-}" ]; then
    exit "${status}"
fi

# The compiler stops at the first error. With -f json it gives each place
# that led to the error, from the student's code to the place it was found.
# The event names the last place in main.cr, with the message of the last
# place. If the formatter can't parse main.cr, the error is a syntax error.
kind=compile
crystal tool format - < main.cr > /dev/null 2>&1 || kind=syntax
crystal build main.cr --no-codegen -f json --no-color --prelude worlds_prelude 2>&1 > /dev/null \
    | jq -r --arg kind "${kind}" --arg raw "${output}" '
        def escape: gsub("\\\\"; "\\\\") | gsub("\t"; "\\t") | gsub("\n"; "\\n") | gsub("\r"; "\\r");
        (map(select(.file | test("(^|/)main\\.cr$"))) | last) as $place
        | (last.message | sub("\\s+$"; "")) as $message
        | ["@error_raised", $kind, ($place.line // "" | tostring), "", $message]
          + (if $place then ["file", "main.cr", "start_column", ($place.column | tostring)] else [] end)
          + (if ($place.size // 0) > 0 then ["end_line", ($place.line | tostring), "end_column", ($place.column + $place.size | tostring)] else [] end)
          + ["raw", $raw]
        | map(tostring | escape) | join("\t")' >> "${INTEROP_CALLS}" 2> /dev/null
exit "${status}"

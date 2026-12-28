#!/usr/bin/env bash

# Synopsis:
# Build the program in a folder once, so bin/run-program.sh can run it any number of times.

# Arguments:
# $1: path to the folder that holds the program, with main.cr as its entry file

# Output:
# The compiler's output, error output and exit code.
# The built program is left in the folder as `program`. Its prints also send
# @stdout_written on the calls pipe (see program/lib/worlds/stdout.cr).

# Example:
# ./bin/build-program.sh path/to/program/folder/

if [ -z "$1" ]; then
    echo "usage: ./bin/build-program.sh path/to/program/folder/" >&2
    exit 1
fi

if [ -n "${INTEROP_CALLS:-}" ]; then
    printf '@launched\ttests.results_per_test\ttests.task_ids\tprograms.stdout\tprograms.stdout_per_line\n' > "${INTEROP_CALLS}"
fi

runner_dir=$(dirname "$(dirname "$(realpath "${BASH_SOURCE[0]}")")")

cd "$1" || exit 1

# Crystal keeps the object files of each program it compiles in a folder of
# CRYSTAL_CACHE_DIR named after the path of the program's entry file, and
# reuses the ones that haven't changed. A program in a new folder would start
# with nothing, and LLVM would compile the whole standard library for it. So a
# new program starts with a copy of the object files that bin/warm-up.sh made
# at image build.
cache_dir="${CRYSTAL_CACHE_DIR:-${HOME}/.cache/crystal}"
warm_dir="${cache_dir}/opt-test-runner-program-warm-up-main.cr"
program_dir="${cache_dir}/$(pwd -P | sed -e 's|^/||' -e 's|/|-|g')-main.cr"
if [ -d "${warm_dir}" ] && [ ! -d "${program_dir}" ]; then
    cp -r "${warm_dir}" "${program_dir}" 2> /dev/null
fi

# The compiler reads program/lib/worlds_prelude.cr in place of the standard
# prelude, so the runner's own files are part of the program.
export CRYSTAL_PATH="${runner_dir}/program/lib:$(crystal env CRYSTAL_PATH)"

exec crystal build main.cr -o program --no-color --prelude worlds_prelude

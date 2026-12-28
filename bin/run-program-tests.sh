#!/usr/bin/env bash

# Synopsis:
# Test bin/build-program.sh and bin/run-program.sh by building the programs in
# program-tests/ and running them with a stand-in for the caller on the other
# end of the two named pipes.

# Output:
# Outputs what differs from the expected calls, output and exit codes.

# Example:
# ./bin/run-program-tests.sh

exit_code=0
work_dir=$(mktemp -d)

# Copies a program's folder to a place the build can write to, and builds it.
# $1: program folder
build_program() {
    rm -rf "${work_dir}/program"
    cp -r "$1" "${work_dir}/program"
    INTEROP_CALLS="${work_dir}/build-events" bin/build-program.sh "${work_dir}/program" > "${work_dir}/build-output" 2>&1
    build_exit_code=$?
}

# Runs the built program, records each call as name:line, and answers each one.
# The program can move twice, and the test chooses the reply to turn_left.
# $1: reply to turn_left
run_program() {
    rm -f "${work_dir}/calls" "${work_dir}/replies"
    mkfifo "${work_dir}/calls" "${work_dir}/replies"
    : > "${work_dir}/received"
    : > "${work_dir}/raw"

    INTEROP_CALLS="${work_dir}/calls" INTEROP_REPLIES="${work_dir}/replies" \
        bin/run-program.sh "${work_dir}/program" > "${work_dir}/output" 2> "${work_dir}/error-output" &
    program=$!

    # A program that never opens the pipes would leave these opens waiting, so they run in the background.
    (
        exec 3< "${work_dir}/calls" 4> "${work_dir}/replies"
        moves=0
        tab=$'\t'
        while IFS= read -r raw <&3; do
            echo "${raw}" >> "${work_dir}/raw"
            name=${raw%%"${tab}"*}
            line=${raw#"${name}"}
            line=${line#"${tab}"}
            # @launched keeps all its features, and other lines only their line.
            [ "${name}" = @launched ] || line=${line%%"${tab}"*}
            echo "${name}:${line}" >> "${work_dir}/received"
            case "${name}" in @*) continue ;; esac
            case "${name}" in
                can_move)
                    if [ "${moves}" -lt 2 ]; then printf 'ok\ttrue\n' >&4; else printf 'ok\tfalse\n' >&4; fi
                    ;;
                move)
                    moves=$((moves + 1))
                    printf 'ok\n' >&4
                    ;;
                turn_left) printf '%b\n' "$1" >&4 ;;
                *) printf 'ok\n' >&4 ;;
            esac
        done
    ) &
    caller=$!

    wait "${program}"
    program_exit_code=$?
    # The caller reads until the program's end of the pipe closes. A program
    # that never opened the pipes leaves the caller waiting, so it is stopped.
    for _ in $(seq 20); do
        kill -0 "${caller}" 2> /dev/null || break
        sleep 0.1
    done
    kill "${caller}" 2> /dev/null
    wait "${caller}" 2> /dev/null
    received=$(tr '\n' ' ' < "${work_dir}/received")
    output=$(tr '\n' ' ' < "${work_dir}/output")
}

check() {
    if [ "$2" != "$3" ]; then
        echo "$1: expected '$3', got '$2'"
        exit_code=1
    fi
}

launched="$(printf '@launched:tests.results_per_test\ttests.task_ids\tprograms.stdout\tprograms.structured_errors')"
expected_calls="${launched} program_started:0 can_move:4 move:5 can_move:4 move:5 can_move:4 turn_left:11 "

echo "maze: one build, then three runs of it"
build_program program-tests/maze
check "maze: build exit code" "${build_exit_code}" 0
check "maze: build output" "$(cat "${work_dir}/build-output")" ""
# The runs below would fail if they needed the code, because only the built program is left.
rm "${work_dir}"/program/*.cr

run_program 'ok'
check "maze, ok: calls" "${received}" "${expected_calls}"
check "maze, ok: output" "${output}" "Starting Finished "
check "maze, ok: exit code" "${program_exit_code}" 0

run_program 'done'
check "maze, done: calls" "${received}" "${expected_calls}"
check "maze, done: output" "${output}" "Starting "
check "maze, done: exit code" "${program_exit_code}" 0

run_program 'error\tYou walked into a wall'
check "maze, error: calls" "${received}" "${expected_calls}"
check "maze, error: output" "${output}" "Starting "
check "maze, error: exit code" "${program_exit_code}" 1

echo "does-not-compile: the build fails and names the line"
build_program program-tests/does-not-compile
check "does-not-compile: build exit code" "${build_exit_code}" 1
if ! grep -q '^In main.cr:5:' "${work_dir}/build-output"; then
    echo "does-not-compile: the build's output doesn't name line 5"
    cat "${work_dir}/build-output"
    exit_code=1
fi

expected="$(printf '@error_raised\tcompile\t5\t\tundefined local variable or method \x27mvoe\x27 for top-level\tfile\tmain.cr\tstart_column\t1\tend_line\t5\tend_column\t5\traw\t')"
check "does-not-compile: error event" "$(sed -n 2p "${work_dir}/build-events" | cut -c 1-${#expected})" "${expected}"

echo "does-not-compile: a run of a program that was never built"
run_program 'ok'
check "does-not-compile: run exit code" "${program_exit_code}" 1
check "does-not-compile: calls" "${received}" ""

echo "runtime-error: the program sends the exception and its frames"
build_program program-tests/runtime-error
run_program 'ok'
check "runtime-error: calls" "$(cut -f 1 "${work_dir}/raw" | tr '\n' ' ')" "@launched program_started move @error_raised @error_frame_added @error_frame_added "
check "runtime-error: error" "$(grep '^@error_raised' "${work_dir}/raw")" "$(printf '@error_raised\truntime\t5\tIndexError\tIndex out of bounds\tfile\tmain.cr\tstart_column\t3')"
check "runtime-error: frames" "$(grep '^@error_frame_added' "${work_dir}/raw" | tr '\n' ' ')" "$(printf '@error_frame_added\t5\tmain.cr\tpick @error_frame_added\t9\tmain.cr\t ')"
check "runtime-error: exit code" "${program_exit_code}" 1

if [ ${exit_code} -eq 0 ]; then
    echo "run-program tests passed"
fi

exit ${exit_code}

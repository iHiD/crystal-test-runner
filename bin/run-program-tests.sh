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
    bin/build-program.sh "${work_dir}/program" > "${work_dir}/build-output" 2>&1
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

launched="$(printf '@launched:tests.results_per_test\ttests.task_ids\tprograms.stdout\tprograms.executed_lines')"
expected_calls="${launched} program_started:0 @line_started:9 @line_started:10 @line_started:4 can_move:4 @line_started:5 move:5 can_move:4 @line_started:5 move:5 can_move:4 @line_started:11 turn_left:11 "

echo "maze: one build, then three runs of it"
build_program program-tests/maze
check "maze: build exit code" "${build_exit_code}" 0
check "maze: build output" "$(cat "${work_dir}/build-output")" ""
# The runs below would fail if they needed the code, because only the built program is left.
rm "${work_dir}"/program/*.cr

run_program 'ok'
check "maze, ok: calls" "${received}" "${expected_calls}@line_started:12 "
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

echo "variables: the traced program reports the values that lines set"
build_program program-tests/variables
check "variables: build exit code" "${build_exit_code}" 0
run_program 'ok'
check "variables: calls" "${received}" "${launched} program_started:0 @line_started:12 @line_started:4 @variable_changed:4 @line_started:5 can_move:5 @line_started:6 move:6 @line_started:7 @variable_changed:7 can_move:5 @line_started:6 move:6 @line_started:7 @variable_changed:7 can_move:5 @line_started:9 @variable_changed:12 @line_started:13 @variable_changed:13 @line_started:14 @variable_changed:14 @line_started:15 turn_left:15 "
check "variables: walked" "$(grep "walked" "${work_dir}/raw")" "$(printf '@variable_changed\t12\twalked\t2')"
check "variables: turns" "$(grep "turns" "${work_dir}/raw" | tail -1)" "$(printf '@variable_changed\t14\tturns\t["left"]')"

echo "many-lines: the tracer stops after 10,000 lines"
build_program program-tests/many-lines
run_program 'ok'
check "many-lines: lines" "$(grep -c '^@line_started' "${work_dir}/raw")" 10000
check "many-lines: stopped" "$(grep '^@lines_stopped' "${work_dir}/raw")" "$(printf '@lines_stopped\t5')"
check "many-lines: last call" "$(tail -1 "${work_dir}/received")" "turn_left:7"

echo "does-not-compile: the build fails and names the line"
build_program program-tests/does-not-compile
check "does-not-compile: build exit code" "${build_exit_code}" 1
if ! grep -q '^In main.cr:5:' "${work_dir}/build-output"; then
    echo "does-not-compile: the build's output doesn't name line 5"
    cat "${work_dir}/build-output"
    exit_code=1
fi

echo "does-not-compile: a run of a program that was never built"
run_program 'ok'
check "does-not-compile: run exit code" "${program_exit_code}" 1
check "does-not-compile: calls" "${received}" ""

if [ ${exit_code} -eq 0 ]; then
    echo "run-program tests passed"
fi

exit ${exit_code}

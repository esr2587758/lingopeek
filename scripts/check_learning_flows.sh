#!/usr/bin/env bash
# Local AppKit interactions and isolated Swift workflows. No personal service credentials.
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
unset AI_API_TOKEN AI_BASE_URL AI_MODEL DEEPSEEK_API_KEY DEEPSEEK_BASE_URL DEEPSEEK_MODEL
unset LINGOPEEK_UI_TEST_LIVE_DESKTOP LINGOPEEK_GRAMMAR_FIXTURE LINGOPEEK_CORPUS_SEED
unset LINGOPEEK_QA_COMPONENT_TESTS LINGOPEEK_LEARNING_SCREENSHOTS LINGOPEEK_CORPUS_EVIDENCE
evidence="$(mktemp -d "${TMPDIR:-/tmp}/lingopeek-study.XXXXXXXX")"
echo "Learning verification in $evidence"
mkdir "$evidence/data" "$evidence/screens" "$evidence/corpus"
export LINGOPEEK_UI_TEST_MODE=1 LINGOPEEK_UI_TEST_NAMED_PASTEBOARD=1
export LINGOPEEK_UI_TEST_DATA_DIRECTORY="$evidence/data"

run_check() {
    local file="$1"
    shift
    if ! "$@" > "$file" 2>&1; then
        tail -n 40 "$file"
        return 1
    fi
    tail -n 1 "$file"
}

swift build --product LingoPeek
swift run LingoPeekCoreChecks
swift run LingoPeekGrammarUIChecks
run_check "$evidence/swift.log" swift test
grep -Eq 'Test run with [1-9][0-9]* tests in .* passed' "$evidence/swift.log"

(
    export LINGOPEEK_LEARNING_SCREENSHOTS="$evidence/screens" LINGOPEEK_CORPUS_EVIDENCE="$evidence/corpus"
    run_check "$evidence/native.log" swift test --skip-build --disable-swift-testing \
        --filter 'BeginnerJourneyUITests|ReviewInteractionTests|CorpusReadingEvidence|ResultRecoveryTests|NuanceInteractionTests|Pronunciation.*Tests|SentenceAudio.*Tests'
    grep -E 'Test Case .* passed' "$evidence/native.log"
    grep -Eq 'Executed (9|[1-9][0-9]+) tests, with 0 failures' "$evidence/native.log"
    for item in hubAboutChecksOnlyWhenRequested selectionThroughReviewAndRestartThenDeletion; do
        run_check "$evidence/$item.log" swift test --skip-build --filter "$item"
        grep -F "Test $item() passed" "$evidence/$item.log"
    done
)

# Some desktop checks assert a pristine history and empty network log at startup.
# Give each one a new process, named pasteboard, local server and storage directory.
desktop_check() (
    local name="$1" path="$evidence/$1"
    mkdir -p "$path/data"
    printf 'lantern' > "$path/selection.txt"
    python3 scripts/learning_fixture.py "$path" > "$path/mock.log" 2>&1 &
    local pid=$!
    trap 'kill -TERM "$pid" 2>/dev/null || true; wait "$pid" 2>/dev/null || true' EXIT
    for _ in {1..100}; do
        if [[ -s "$path/port" ]]; then break; fi
        sleep 0.05
    done
    local port
    port="$(cat "$path/port")"
    [[ "$port" =~ ^[0-9]+$ ]]
    export AI_BASE_URL="http://127.0.0.1:$port/v1" AI_API_TOKEN=fixture-only AI_MODEL=desktop-qa
    export LINGOPEEK_UI_TEST_DATA_DIRECTORY="$path/data" LINGOPEEK_UI_TEST_SELECTION_FILE="$path/selection.txt"
    export LINGOPEEK_UI_TEST_BYPASS_SETUP=1 LINGOPEEK_UI_TEST_INPUT=1
    export LINGOPEEK_QA_COMPONENT_TESTS=1 LINGOPEEK_QA_COMPONENT_EVIDENCE="$path"
    export LINGOPEEK_QA_COMPONENT_MOCK_RUN="$path" LINGOPEEK_QA_COMPONENT_MOCK_LOG="$path/mock.log"
    run_check "$path/test.log" swift test --skip-build --filter "DesktopComponentTests/$name"
    grep -F "Test $name() passed" "$path/test.log"
    if grep -E '^(403|422|504) ' "$path/mock.log"; then exit 1; fi
)

swift test list --skip-build | sed -n 's/.*\.DesktopComponentTests\/\([[:alnum:]_]*\)().*/\1/p' > "$evidence/desktop-tests"
[[ -s "$evidence/desktop-tests" ]]
while read -r name; do desktop_check "$name"; done < "$evidence/desktop-tests"
echo "Learning checks passed. Captures and logs in $evidence"

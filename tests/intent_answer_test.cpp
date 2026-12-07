// src/intent_answer.h: an answer to intents_module, against a fake intents_module.
// nix build .#checks.<system>.intent-answer; CI: .github/workflows/unit-tests.yml
#include "intent_answer.h"

#include <cstdio>
#include <functional>
#include <vector>

static int failures = 0;
#define CHECK(cond)                                                                    \
    do {                                                                               \
        if (!(cond)) {                                                                 \
            std::printf("FAIL %s:%d: %s\n", __FILE__, __LINE__, #cond);                \
            ++failures;                                                                \
        }                                                                              \
    } while (0)

using intent_answer::Outcome;

// A fake intents_module: its replies to each call in turn, `{ answered, taken }`; past the list it
// doesn't answer. It records the calls it got and the waits asked for before each retry.
struct FakeIntents {
    std::vector<std::pair<bool, bool>> replies;
    int calls = 0;
    std::vector<int> waits;
    bool ended = false;
    Outcome outcome = Outcome::Taken;
    int endedAfter = 0;

    void answer(int attempts = intent_answer::kAttempts)
    {
        intent_answer::send(
            [this](int attempt, intent_answer::Reply reply) {
                ++calls;
                CHECK(attempt == calls);
                const auto r = calls <= int(replies.size()) ? replies[calls - 1] : std::make_pair(false, false);
                reply(r.first, r.second);
            },
            [this](int ms, std::function<void()> fn) {
                waits.push_back(ms);
                fn();
            },
            [this](Outcome o, int n) {
                CHECK(!ended);
                ended = true;
                outcome = o;
                endedAfter = n;
            },
            attempts);
    }
};

int main()
{
    {
        // The first call gets no reply: the answer may not have arrived, so it goes again, and
        // intents_module has it.
        FakeIntents f;
        f.replies = { { false, false }, { true, true } };
        f.answer();
        CHECK(f.ended && f.outcome == Outcome::Taken);
        CHECK(f.calls == 2 && f.endedAfter == 2);
        CHECK(f.waits.size() == 1 && f.waits[0] == intent_answer::kRetryMs);
    }
    {
        // A refusal is final: intents_module no longer waits for this answer. Not sent again.
        FakeIntents f;
        f.replies = { { true, false } };
        f.answer();
        CHECK(f.ended && f.outcome == Outcome::Refused);
        CHECK(f.calls == 1 && f.waits.empty());
    }
    {
        // A copy of an answer that did arrive the first time is refused: still one outcome.
        FakeIntents f;
        f.replies = { { false, false }, { true, false } };
        f.answer();
        CHECK(f.ended && f.outcome == Outcome::Refused && f.calls == 2);
    }
    {
        // No reply at all: a few calls, each wait longer, then it is given up and said so.
        FakeIntents f;
        f.answer();
        CHECK(f.ended && f.outcome == Outcome::Unanswered);
        CHECK(f.calls == intent_answer::kAttempts && f.endedAfter == intent_answer::kAttempts);
        CHECK(int(f.waits.size()) == intent_answer::kAttempts - 1);
        for (std::size_t i = 1; i < f.waits.size(); ++i)
            CHECK(f.waits[i] > f.waits[i - 1]);
    }
    {
        // One call only (the app is closing): no reply ends it at once.
        FakeIntents f;
        f.answer(1);
        CHECK(f.ended && f.outcome == Outcome::Unanswered && f.calls == 1 && f.waits.empty());
    }
    {
        // Taken at once: one call, no wait.
        FakeIntents f;
        f.replies = { { true, true } };
        f.answer();
        CHECK(f.ended && f.outcome == Outcome::Taken && f.calls == 1 && f.waits.empty());
    }
    if (failures) {
        std::printf("%d failure(s)\n", failures);
        return 1;
    }
    std::printf("PASS: an answer to intents_module goes again while unanswered, never once refused\n");
    return 0;
}

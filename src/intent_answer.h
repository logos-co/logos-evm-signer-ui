#pragma once

#include <functional>

// An answer to intents_module, sent until intents_module has it. A call that gets no reply (a
// transport failure, or none within its timeout) may not have arrived, so it is sent again, up to
// `attempts` in all: safe, as intents_module refuses a second copy of an answer it already has.
// A reply is final. A refusal means intents_module no longer waits for this answer (answered
// already, withdrawn by its asker, or past its backstop): sending it again would change nothing.
// Plain C++, so tests/unit can drive it with a fake intents_module.
namespace intent_answer {

enum class Outcome { Taken, Refused, Unanswered };

// One call's end: `answered` once intents_module replied, and then whether it took the answer (`taken`).
using Reply = std::function<void(bool answered, bool taken)>;
// Makes call number `attempt` (from 1), and hears its end through `reply`.
using Call = std::function<void(int attempt, Reply reply)>;
// Runs `fn` after `delayMs`.
using Later = std::function<void(int delayMs, std::function<void()> fn)>;
// The outcome, once, with the calls made.
using Done = std::function<void(Outcome outcome, int calls)>;

// For an answer that reports what already happened (a wallet opened, a request refused).
constexpr int kAttempts = 3;
constexpr int kRetryMs = 1000;

inline void send(Call call, Later later, Done done, int attempts = kAttempts, int attempt = 1)
{
    call(attempt, [=](bool answered, bool taken) {
        if (answered) {
            done(taken ? Outcome::Taken : Outcome::Refused, attempt);
            return;
        }
        if (attempt >= attempts) {
            done(Outcome::Unanswered, attempt);
            return;
        }
        later(kRetryMs * attempt, [=] { intent_answer::send(call, later, done, attempts, attempt + 1); });
    });
}

} // namespace intent_answer

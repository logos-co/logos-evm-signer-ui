#pragma once

// The logos_sdk.h logos-module-builder generates for evm_signer_ui_backend, faked: the calls
// EvmSignerUiBackend makes, with the generated signatures (`nix build .#generate`).
//
// signer_manager_module holds a queue of requests and a list of wallets, and answers at once. A
// synchronous call waits in a nested event loop, where anything else can run: a test puts that
// in `during`, and it runs once inside the named call, after pending() has read the queue, as a
// reply already on its way would have. intents_module records each respond and answers it from
// the event loop with the next of the test's answers (taken, once they run out); a held one waits
// for release().

#include <QCoreApplication>
#include <QHash>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QList>
#include <QObject>
#include <QString>
#include <QStringList>

#include <cstdint>
#include <functional>
#include <string>
#include <utility>

#include "logos_module_context.h"

struct Timeout {
    Timeout() = default;
    explicit Timeout(int ms) : ms(ms) {}
    int ms = 0;
};

namespace logos {
struct CallError {
    std::string code;
    std::string message;
    std::string origin;
    bool ok() const { return code.empty(); }
};
template <typename T>
struct AsyncResult {
    T value{};
    CallError error;
    bool ok() const { return error.ok(); }
};
enum class SubStatus { Armed = 1, Lost = 2, Abandoned = 3, Held = 4 };
} // namespace logos

namespace fake {
inline QString json(const QJsonObject &o) { return QString::fromUtf8(QJsonDocument(o).toJson(QJsonDocument::Compact)); }
inline QString ok() { return json({ { QStringLiteral("ok"), true } }); }
} // namespace fake

struct SignerManagerModule {
    struct Request {
        QString handle;
        QString state;  // offered, rendered or signing
    };
    QList<Request> requests;
    QJsonArray wallets;
    // What approve() does: "approved" settles the request, "signing" hands it to a device.
    QString approveTo = QStringLiteral("approved");
    // approve() does that, but its reply is lost (no answer within the call's timeout).
    bool approveLost = false;
    // What unlock_wallet() and change_keys() answer.
    QString unlockReply = fake::ok();
    QString changeKeysReply = fake::ok();
    // What unlock_progress() answers.
    QString progressReply = fake::ok();
    // wallet_settings() gets no answer.
    bool walletsFail = false;
    // Run once inside the named call.
    QHash<QString, std::function<void()>> during;
    // Every call, as "method" or "method handle".
    QStringList calls;

    std::function<void(const QString &)> offered;
    std::function<void(const QString &, const QString &)> settled;

    // The manager settles `handle`: it leaves the queue, and its event reaches the backend.
    void settle(const QString &handle, const QString &state) {
        drop(handle);
        if (settled) settled(handle, state);
    }
    void offer(const QString &handle) {
        requests.append({ handle, QStringLiteral("offered") });
        if (offered) offered(handle);
    }
    int count(const QString &call) const { return int(calls.count(call)); }

    QString pending(logos::CallError * = nullptr, Timeout = Timeout()) {
        calls << QStringLiteral("pending");
        QJsonArray items;
        for (const Request &r : requests)
            items.append(QJsonObject{ { QStringLiteral("handle"), r.handle }, { QStringLiteral("state"), r.state } });
        inside(QStringLiteral("pending"));
        return fake::json({ { QStringLiteral("ok"), true }, { QStringLiteral("pending"), items } });
    }
    QString acknowledge(const QString &handle, logos::CallError * = nullptr, Timeout = Timeout()) {
        calls << QStringLiteral("acknowledge ") + handle;
        inside(QStringLiteral("acknowledge"));
        Request *r = find(handle);
        if (!r) return refusal(QStringLiteral("no such request"));
        if (r->state == QStringLiteral("signing")) return refusal(QStringLiteral("already approved; its signer is working"));
        for (Request &o : requests)
            if (o.state == QStringLiteral("rendered")) o.state = QStringLiteral("offered");
        r->state = QStringLiteral("rendered");
        return shown(handle);
    }
    QString approval_signers(const QString &handle, logos::CallError * = nullptr, Timeout = Timeout()) {
        calls << QStringLiteral("approval_signers ") + handle;
        return shown(handle);
    }
    QString choose_signer(const QString &handle, const QString &, const QString &, logos::CallError * = nullptr,
                          Timeout = Timeout()) {
        calls << QStringLiteral("choose_signer ") + handle;
        return shown(handle);
    }
    QString approve(const QString &handle, const QString &, const QString &, logos::CallError * = nullptr,
                    Timeout = Timeout()) {
        calls << QStringLiteral("approve ") + handle;
        inside(QStringLiteral("approve"));
        Request *r = find(handle);
        if (!r) return refusal(QStringLiteral("no such request"));
        if (approveTo == QStringLiteral("signing")) {
            r->state = QStringLiteral("signing");
            if (approveLost) return QString();
            return fake::json({ { QStringLiteral("ok"), true }, { QStringLiteral("state"), QStringLiteral("signing") } });
        }
        drop(handle);
        if (approveLost) return QString();
        return fake::json({ { QStringLiteral("ok"), true }, { QStringLiteral("signed_count"), 1 } });
    }
    bool reject(const QString &handle, logos::CallError * = nullptr, Timeout = Timeout()) {
        calls << QStringLiteral("reject ") + handle;
        drop(handle);
        return true;
    }
    QString unattended_signatures(logos::CallError * = nullptr, Timeout = Timeout()) {
        calls << QStringLiteral("unattended_signatures");
        return fake::json({ { QStringLiteral("ok"), true }, { QStringLiteral("signed"), QJsonArray() } });
    }
    QString wallet_settings(logos::CallError * = nullptr, Timeout = Timeout()) {
        calls << QStringLiteral("wallet_settings");
        const QJsonArray listed = wallets;
        inside(QStringLiteral("wallet_settings"));
        if (walletsFail) return QString();
        return fake::json({ { QStringLiteral("ok"), true }, { QStringLiteral("wallets"), listed } });
    }
    QString roster(logos::CallError * = nullptr, Timeout = Timeout()) {
        calls << QStringLiteral("roster");
        inside(QStringLiteral("roster"));
        return fake::json({ { QStringLiteral("ok"), true }, { QStringLiteral("accounts"), QJsonArray() } });
    }
    QString access_requests(logos::CallError * = nullptr, Timeout = Timeout()) {
        calls << QStringLiteral("access_requests");
        return fake::json({ { QStringLiteral("ok"), true }, { QStringLiteral("requests"), QJsonArray() } });
    }
    // The wallet steps and password calls: taken.
    template <typename... A> QString unlock_wallet(A &&...) {
        calls << QStringLiteral("unlock_wallet");
        inside(QStringLiteral("unlock_wallet"));
        return unlockReply;
    }
    template <typename... A> QString unlock_progress(A &&...) { calls << QStringLiteral("unlock_progress"); return progressReply; }
    template <typename... A> bool cancel_unlock(A &&...) { calls << QStringLiteral("cancel_unlock"); return true; }
    template <typename... A> QString lock_wallets(A &&...) { calls << QStringLiteral("lock_wallets"); return fake::ok(); }
    template <typename... A> QString set_rule(A &&...) { calls << QStringLiteral("set_rule"); return fake::ok(); }
    template <typename... A> QString change_keys(A &&...) {
        calls << QStringLiteral("change_keys");
        inside(QStringLiteral("change_keys"));
        return changeKeysReply;
    }
    template <typename... A> QString set_names(A &&...) { calls << QStringLiteral("set_names"); return fake::ok(); }
    template <typename... A> QString create_password(A &&...) { calls << QStringLiteral("create_password"); return fake::ok(); }
    template <typename... A> QString rename_password(A &&...) { calls << QStringLiteral("rename_password"); return fake::ok(); }
    template <typename... A> QString change_password(A &&...) { calls << QStringLiteral("change_password"); return fake::ok(); }
    template <typename... A> QString remove_password(A &&...) { calls << QStringLiteral("remove_password"); return fake::ok(); }
    template <typename... A> QString acknowledge_access(A &&...) { calls << QStringLiteral("acknowledge_access"); return fake::ok(); }
    template <typename... A> QString approve_access(A &&...) { calls << QStringLiteral("approve_access"); return fake::ok(); }
    template <typename... A> bool reject_access(A &&...) { calls << QStringLiteral("reject_access"); return true; }

    template <typename F> bool onApproval_offered(F f) { offered = f; return true; }
    template <typename F> bool onApproval_settled(F f) { settled = f; return true; }
    template <typename F> bool onSigned_without_asking(F) { return true; }
    template <typename F> bool onAccounts_changed(F) { return true; }
    template <typename F> bool onWallets_changed(F) { return true; }
    template <typename F> bool onWallets_locked(F) { return true; }
    template <typename F> bool onAccess_requested(F) { return true; }
    template <typename F> bool onAccess_settled(F) { return true; }

private:
    void inside(const QString &method) {
        if (const std::function<void()> f = during.take(method)) f();
    }
    Request *find(const QString &handle) {
        for (Request &r : requests)
            if (r.handle == handle) return &r;
        return nullptr;
    }
    void drop(const QString &handle) {
        for (int i = 0; i < requests.size(); ++i)
            if (requests.at(i).handle == handle) requests.removeAt(i--);
    }
    static QString refusal(const QString &why) {
        return fake::json({ { QStringLiteral("ok"), false }, { QStringLiteral("error"), why } });
    }
    static QString shown(const QString &handle) {
        return fake::json({
            { QStringLiteral("ok"), true },
            { QStringLiteral("handle"), handle },
            { QStringLiteral("bundle_id"), QStringLiteral("b-") + handle },
            { QStringLiteral("requester"), QStringLiteral("probe") },
            { QStringLiteral("render_lines"), QJsonArray{ QStringLiteral("Sign this") } },
            { QStringLiteral("claim_lines"), QJsonArray() },
            { QStringLiteral("signer"), QStringLiteral("keystore_module") },
            { QStringLiteral("signers"), QJsonArray() },
        });
    }
};

struct TokenListModule {
    template <typename... A> QString get_tokens_by_address(A &&...) { return QString(); }
};

struct Intents {
    // How intents_module answers a respond: it takes it, refuses it (it no longer holds the
    // delivery), the call fails (no reply within its timeout), or the reply waits for release().
    enum class Answer { Taken, Refused, CallFailed, Held };
    struct Respond {
        QString dispatch;
        bool ok;
        QString error;
    };
    struct State {
        QList<Answer> answers;  // for the next responds, in order
        QList<Respond> responds;
        QList<std::function<void()>> held;
        // The backend's subscription status handler: a new generation is a restarted intents_module.
        std::function<void(logos::SubStatus, std::uint64_t)> status;
        void armed(std::uint64_t generation) {
            if (status) status(logos::SubStatus::Armed, generation);
        }
        void lost() {
            if (status) status(logos::SubStatus::Lost, 0);
        }
        // The answers still to come when a test ends go with it.
        QObject events;
        // Answers the first held respond, as taken.
        bool release() {
            if (held.isEmpty()) return false;
            held.takeFirst()();
            return true;
        }
    };
    State *state;

    template <typename F> bool onSettled(F) { return true; }
    void onSubscriptionStatus(std::function<void(logos::SubStatus, std::uint64_t)> f) { state->status = std::move(f); }

    void respondAsyncResult(const QString &dispatch, bool ok, const QString &, const QString &error,
                            std::function<void(logos::AsyncResult<QString>)> callback, Timeout = Timeout()) {
        state->responds.append({ dispatch, ok, error });
        const Answer a = state->answers.isEmpty() ? Answer::Taken : state->answers.takeFirst();
        logos::AsyncResult<QString> r;
        if (a == Answer::CallFailed) r.error = { "call_failed", "timed out", "intents_module" };
        else r.value = a == Answer::Refused ? QStringLiteral("{\"ok\":false}") : QStringLiteral("{\"ok\":true}");
        if (a == Answer::Held) {
            state->held.append([callback, r] { callback(r); });
            return;
        }
        QMetaObject::invokeMethod(&state->events, [callback, r] { callback(r); }, Qt::QueuedConnection);
    }
};

struct LogosModules {
    SignerManagerModule signer_manager_module;
    TokenListModule token_list_module;
    Intents::State intents;

    Intents bind_intents(const QString &) { return Intents{ &intents }; }
};

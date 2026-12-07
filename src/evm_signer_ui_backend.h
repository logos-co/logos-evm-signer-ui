#pragma once

#include <QHash>
#include <QList>
#include <QObject>
#include <QString>
#include <QStringList>
#include <QJsonObject>
#include <QDateTime>
#include <QElapsedTimer>
#include <QTimer>

#include "intent_answer.h"
#include "rep_evm_signer_ui_source.h"
#include "logos_module_context.h"
#include "sheet_lines.h"

struct LogosTxDecoder;

// The signer UI backend.
//
// Every signer manager call is made here, over the generated typed client: one client,
// one session token, negotiated once and reused. The QML half renders and takes
// the password; it makes no module calls of its own.
//
// The manager's render lines pass through untouched; the backend may not
// reformat or re-order them. It additionally decodes the calldata found IN those
// lines, offline, via the linked-in logos-tx-decoder, and publishes the reading
// separately as `interpretationLines`. It has no client for any wallet or chain
// module, so the decode can only ever describe bytes already on screen.
//
// Under that decode it may add what `token_list_module` — an OPTIONAL dependency
// — calls the address being signed to, and the amount in that token's units. A
// NAME, never a check of the code: it cannot move the decoder's tiers, it says
// which list answered, and absent is a normal state.
class EvmSignerUiBackend : public EvmSignerUiSimpleSource,
                           public LogosModuleContext
{
public:
    ~EvmSignerUiBackend() override;

    void refresh() override;
    void refreshUnattended() override;
    bool acknowledge(QString handle) override;
    bool chooseSigner(QString handle, QString signer) override;
    bool approve(QString handle, QString bundleId, QString password) override;
    bool reject(QString handle) override;
    void dismiss() override;
    bool qrPress() override;
    bool qrCancel() override;

    void refreshWallets() override;
    bool unlockWallet(QString seed, QString way, QString holder, QString secret, QString passwordsJson) override;
    bool retryUnlock(QString passwordsJson) override;
    bool cancelUnlock() override;
    bool lockWallets(QString seedsJson) override;
    bool setRule(QString seed, QString waysJson, QString holder, QString secret, QString passwordsJson) override;
    bool changeKeys(QString seed, bool newIndex, QString holder, QString secret, QString passwordsJson,
                    int generation) override;
    bool setNames(QString seed, QString name, QString privateName) override;
    QString createPassword(QString name, QString password) override;
    bool renamePassword(QString id, QString name) override;
    bool changePassword(QString id, QString oldPassword, QString newPassword) override;
    bool removePassword(QString id) override;
    bool showOpen(QString handle) override;
    bool consentOpen(QString handle, QString bundleId, QString group) override;
    bool rejectOpen(QString handle) override;
    void unlockAskClosed(QString seed) override;
    void unlockAskSkipped(QString seed) override;

    /// intents_module's delivery, through the generated glue, which takes it from intents_module
    /// only. Taken at once; `evm.signing.approve` is answered when its request settles,
    /// `wallets.unlock` when its wallets are unlocked or the person closes the sheet. Refused once
    /// the unload is done (m_unloadDone).
    QString deliver(const QString &dispatch, const QString &intent, const QString &paramsJson,
                    const QString &requester);

protected:
    void onContextReady() override;
    /// The app is closing: every delivery waiting here hears what is true (answerOnUnload()), once
    /// the decision call under way has returned, and the unload waits until every delivery taken
    /// has been answered (m_open); all within kUnloadBudgetMs. Nothing new is started (closing()).
    LogosShutdown aboutToUnload() override;

private:
    /// A delivery, as intents_module handed it over.
    struct Delivery {
        QString dispatch;
        QString intent;
        QJsonObject params;
        QString requester;
        /// m_intentsEpoch when it was taken: from an intents_module that is gone once that moves.
        quint64 epoch = 0;
    };
    /// Take a delivery now, or after the decision call under way has returned (m_deciding).
    void take(const Delivery &d);
    void process(const Delivery &d);
    /// Bracket a decision call: one that waits for the manager while a delivery could change what
    /// it decides about. Deliveries taken meanwhile wait, and go in order once the last such call
    /// has returned.
    void beginDecision();
    void endDecision();
    void takeHeld();
    /// `d` came from an intents_module that has restarted since: dropped unanswered, and logged.
    bool stale(const Delivery &d);
    /// The unload answers what waits here. Not while a decision call is under way, whose answer
    /// would change what they hear: once the last returns, or at kUnloadDecisionMs.
    void answerWaitingOnUnload();
    /// What `d` hears when the app closes with it still waiting: ok or cancelled when that is
    /// final, else failed, as its request may still be decided or signed.
    void answerOnUnload(const Delivery &d);
    /// A delivery deliver() took has been answered (its last call replied or gave up), or dropped
    /// unanswered. The last one an unload waits for finishes it.
    void deliveryEnded();
    /// unloadFinished(), once, when the unload began and nothing it waits for is left: no delivery
    /// unanswered (m_open) and no decision call under way (m_deciding).
    void finishUnloadIfDone();
    /// The unload's time is up: it finishes with whatever is still out, which is logged.
    void unloadDeadlinePassed();
    /// The Timeout for a call made as the app closes: short, and never past the unload's deadline.
    int unloadCallMs() const;
    /// The app is closing: `what` isn't started, and that is logged.
    bool closing(const char *what) const;
    /// This backend changed what is on screen or decided something: a pending() reply read across
    /// it is out of date.
    void queueChanged();

    void clearRendered();
    /// Who signs the request on screen, and who else could, from the manager's reply.
    void applySigner(const QJsonObject &r);
    /// Read the signers again: one was plugged in or out, or the default moved.
    void refreshSigners();
    /// The manager's signers for the request on screen, applied; `presence` is the chosen one's.
    bool readSigners(QString *presence);
    /// Decode the calldata in `lines`. Empty on any failure — the verbatim
    /// lines are complete on their own, so a decoder problem must not surface
    /// as an approval problem.
    QStringList interpret(const QStringList &lines) const;
    /// What a token list calls this leg's address, or nothing. Empty whenever the
    /// module is absent, which is the ordinary case on a signing device.
    QStringList tokenListLines(const QJsonObject &leg) const;
    void startDwell();
    /// Refresh on a clean event-loop stack. Use this from event callbacks:
    /// calling out synchronously from an IPC callback deadlocks the reply.
    void refreshSoon();
    /// A QR wallet's request on screen: draw its session here, so the scanner opens no window.
    void qrClaim();
    /// The request is gone: let the scanner go, off the IPC stack.
    void qrRelease();
    void qrPoll();
    /// Is a QR wallet's unlock step drawn here now?
    bool qrUnlocking() const;

    /// A step that may need the device: `unlock_wallet`, `set_rule` or `change_keys` with `body`.
    /// Its secret parts are wiped once sent. `generation`: the one `change_keys` makes keys from.
    bool beginStep(const QString &method, const QString &seed, const QString &holder, QJsonObject body,
                   QString secret, QString passwordsJson, int generation = -1);
    /// A step call for `seed` replied `reply`: none (no `ok`) leaves its outcome unknown, and only
    /// a step taken (`ok`) settles that; a refusal says nothing of the unanswered one.
    void stepAnswered(const QString &seed, const QJsonObject &reply);
    /// Follow the device step under way, and end it once it settles.
    void unlockPoll();
    void endStep(const QString &seed, bool ok);
    /// A wallet call's reply: true when the manager said ok, else its error under the Wallets view.
    bool walletReply(const QString &reply, const QString &fallback);

    /// Put the delivered request on screen, or answer that the manager holds no such request.
    void approvalDelivered(const Delivery &d);
    /// The manager holds `handle` and it waits for the person: offered or on screen.
    bool awaitsDecision(const QString &handle);
    /// Answer every delivery waiting on `handle`, once. None: nobody asked for it.
    void answerApproval(const QString &handle, bool ok, const QString &error);
    /// Answer at once what needs no person, else bring up the first wallet to unlock.
    void unlockDelivered(const Delivery &d);
    /// What a `wallets.unlock` asks for, in order.
    QStringList unlockTargets(const QJsonObject &params) const;
    bool isUnlocked(const QString &seed) const;
    /// The next wallet the ask names that is still locked, else end the ask with `ok`.
    void nextUnlockAsk(bool ok);
    /// Answer the `wallets.unlock` waiting: ok once any of its wallets unlocked.
    void endUnlockAsk(bool ok);
    /// A `wallets.unlock` has its sheet up, whether or not its dispatch is still answerable.
    bool unlockAsking() const;
    /// Answer `dispatch` (of `intent`): sent again while intents_module doesn't reply, up to
    /// `attempts` calls of `timeoutMs` (0: the usual budget), and logged unless it is taken
    /// (intent_answer.h). Not sent again once intents_module has restarted, or past the unload's
    /// deadline. The delivery ends (deliveryEnded()) once its answer has. False when there was
    /// nothing to send.
    bool respondIntent(const QString &dispatch, const QString &intent, bool ok, const QString &error,
                       int attempts = intent_answer::kAttempts, int timeoutMs = 0);
    /// intents_module went away, or came back as a new instance: the dispatches it handed over
    /// went with it, so they are dropped, wherever they wait (m_intentsEpoch). What is on screen
    /// stays, the manager's to decide.
    void intentsLost();
    /// The manager no longer lists `handle`: it settled without this backend hearing of it (its
    /// subscription was lost, or the manager restarted). It leaves the screen, and the delivery
    /// waiting on it hears what is known: ok or cancelled when decided here, else failed.
    void settledUnseen(const QString &handle);
    /// The request on screen was approved, but its signer's step ended without a signature: the
    /// manager has it on screen again, saying why (`why`). It is shown again, to approve anew.
    void signingEnded(const QString &why);
    /// What the person decided here, by the manager's handle: `approved` (signed), `signing` (a
    /// device works on it), `rejected`; for opens, `consented` or `refused`.
    void rememberDecision(const QString &handle, const QString &decision);

    /// The manager's handle -> intents_module's dispatches waiting on it, in the order they came.
    /// An app asking again doesn't withdraw its earlier ask: each hears the outcome.
    QHash<QString, QStringList> m_approvalDispatches;
    /// Decision calls under way (beginDecision()), and the deliveries waiting for them to return.
    int m_deciding = 0;
    QList<Delivery> m_held;
    /// Deliveries whose own call to the manager is out (approvalDelivered(), unlockDelivered()), by
    /// dispatch: the unload and a restart reach them here, and the call finds them gone.
    QHash<QString, Delivery> m_lookedInto;
    /// aboutToUnload() has answered what waited here: a delivery after it is answered at once.
    bool m_unloading = false;
    /// Deliveries deliver() took whose answer hasn't ended, or that weren't dropped yet: one waiting
    /// for its turn, held, asked about, waiting here, or its answer's calls under way.
    int m_open = 0;
    /// aboutToUnload() returned Asynchronous: unloadFinished() runs once, when m_open and
    /// m_deciding reach 0, or at kUnloadBudgetMs.
    bool m_unloadWaits = false;
    /// The unload has answered what waited here (answerWaitingOnUnload()).
    bool m_unloadAnswered = false;
    /// Since aboutToUnload(): the unload's calls share what is left of its budget.
    QElapsedTimer m_unloadClock;
    /// The unload is done (unloadFinished() called, or aboutToUnload() returned Synchronous): the
    /// host may tear this down before an answer goes out, so deliver() refuses from then on.
    bool m_unloadDone = false;
    /// Bumped by queueChanged(); refresh() drops a pending() reply read across a bump.
    quint64 m_queueGen = 0;
    /// See rememberDecision(); the newest few only.
    QHash<QString, QString> m_decided;
    QStringList m_decidedOrder;
    /// Handles the manager stopped listing, and since when (ms of m_clock): one gone for a while
    /// settled unseen. A settle event normally arrives first; the wait keeps a poll that ran
    /// before it from answering for it.
    QHash<QString, qint64> m_unlisted;
    QElapsedTimer m_clock;
    /// The establishment of intents_module the dispatches came from; 0 before the first.
    quint64 m_intentsGeneration = 0;
    /// Bumped by intentsLost(): a delivery or answer from before it is from a gone intents_module.
    quint64 m_intentsEpoch = 0;
    /// The subscription was lost since it was last armed: intentsLost() ran already, and the new
    /// generation's own deliveries may have come since.
    bool m_intentsDown = false;
    /// The `wallets.unlock` dispatch waiting, the wallets after the one asked now, and whether
    /// one of them unlocked.
    QString m_unlockDispatch;
    QStringList m_unlockQueue;
    bool m_unlockedSome = false;

    /// The scanner's handle for this app's claim on drawing sessions; empty while none is held,
    /// or where qr_scanner_module isn't installed.
    QString m_qrHandle;
    /// Names the codes in `qrFramesJson`, which the scanner then doesn't send again.
    QString m_qrFramesId;
    QTimer m_qrPoll;
    /// Follows a wallet's device step.
    QTimer m_unlockPoll;
    /// The Wallets view's backstop.
    QTimer m_walletsPoll;
    bool m_walletsInFlight = false;
    /// The wallet the step call under way is for (beginStep()): its outcome isn't known yet.
    QString m_stepSeed;
    /// The wallet whose step call got no answer while the Unlock ask is up: the manager may have
    /// started it all the same. Until a step for it is taken (`ok`), or the ask ends or is replaced.
    QString m_stepUnanswered;
    /// Bumped as each wallet_settings read starts.
    quint64 m_walletReads = 0;
    /// New keys asked for a wallet, by seed: the generation they were made from, and m_walletReads
    /// then. Kept while no read started after it: one before it may list the old generation, and
    /// a repeat would make keys again. Also when the call got no answer, as the manager may have
    /// made them.
    struct KeyChange {
        int generation;
        quint64 read;
    };
    QHash<QString, KeyChange> m_keyChanges;

    /// Built once: it parses ~430KB of ABI JSON. Null if that ever fails, in
    /// which case interpretation is simply absent.
    LogosTxDecoder *m_decoder = nullptr;

    /// Guards against the poll timer stacking a refresh behind one that is
    /// still blocked in a synchronous call.
    bool m_inFlight = false;

    /// Until when an "Approved" confirmation outranks the queue status.
    QDateTime m_confirmUntil;

    /// Which error under the sheet the poll or a signer change may clear.
    sheet::ErrorHold m_errors;

    // Guards against a render painted into a hidden or just-appeared sheet
    // being approved by a click that was already travelling.
    QTimer m_dwell;
    // Polls the queue. Events are the fast path; this is the backstop that
    // makes a missed subscription edge cost latency rather than correctness.
    QTimer m_poll;
};

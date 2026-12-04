#pragma once

#include <QHash>
#include <QObject>
#include <QString>
#include <QStringList>
#include <QJsonObject>
#include <QDateTime>
#include <QTimer>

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
    bool changeKeys(QString seed, bool newIndex, QString holder, QString secret, QString passwordsJson) override;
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
    /// `wallets.unlock` when its wallets are unlocked or the person closes the sheet.
    QString deliver(const QString &dispatch, const QString &intent, const QString &paramsJson,
                    const QString &requester);

protected:
    void onContextReady() override;

private:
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
    /// Its secret parts are wiped once sent.
    bool beginStep(const QString &method, const QString &seed, const QString &holder, QJsonObject body,
                   QString secret, QString passwordsJson);
    /// Follow the device step under way, and end it once it settles.
    void unlockPoll();
    void endStep(const QString &seed, bool ok);
    /// A wallet call's reply: true when the manager said ok, else its error under the Wallets view.
    bool walletReply(const QString &reply, const QString &fallback);

    /// Put the delivered request on screen, or answer that the manager holds no such request.
    void approvalDelivered(const QString &dispatch, const QString &handle, const QString &requester);
    /// The manager holds `handle` and it waits for the person: offered or on screen.
    bool awaitsDecision(const QString &handle);
    /// Answer the delivery waiting on `handle`, once. None: it came by the view's QML path.
    void answerApproval(const QString &handle, bool ok, const QString &error);
    /// Answer at once what needs no person, else bring up the first wallet to unlock.
    void unlockDelivered(const QString &dispatch, const QJsonObject &params, const QString &requester);
    /// What a `wallets.unlock` asks for, in order (see SignerView.unlockTargets, the QML path's).
    QStringList unlockTargets(const QJsonObject &params) const;
    bool isUnlocked(const QString &seed) const;
    /// The next wallet the ask names that is still locked, else end the ask with `ok`.
    void nextUnlockAsk(bool ok);
    /// Answer the `wallets.unlock` waiting: ok once any of its wallets unlocked.
    void endUnlockAsk(bool ok);
    void respondIntent(const QString &dispatch, bool ok, const QString &error);

    /// The manager's handle -> intents_module's dispatch waiting on it.
    QHash<QString, QString> m_approvalDispatches;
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

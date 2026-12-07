// EvmSignerUiBackend itself, as intents_module delivers to it and the host unloads it, with fakes
// of the generated SDK (fakes/): the unload waits for every delivery deliver() took until its
// answer's reply, starts nothing new, refuses deliveries once it is done, and a queue read across
// a change made here is not acted on.

#include "evm_signer_ui_backend.h"
#include "logos_sdk.h"

#include <QtTest>

#include <memory>

namespace {
const QString kApprove = QStringLiteral("evm.signing.approve");
const QString kUnlock = QStringLiteral("wallets.unlock");

QString approveParams(const QString &handle) { return QStringLiteral("{\"handle\":\"%1\"}").arg(handle); }
QString unlockParams(const QString &seed) { return QStringLiteral("{\"seeds\":[\"%1\"]}").arg(seed); }
QJsonObject wallet(const QString &seed, bool locked, int generation = 1)
{
    return QJsonObject{ { QStringLiteral("seed"), seed }, { QStringLiteral("locked"), locked },
                        { QStringLiteral("generation"), generation } };
}
// A wallet step the manager hands to the device.
const QString kDeviceStep = QStringLiteral("{\"ok\":true,\"state\":\"device\",\"handle\":\"u1\"}");
} // namespace

class LifecycleTest : public QObject {
    Q_OBJECT

    std::unique_ptr<LogosModules> m_modules;
    std::unique_ptr<EvmSignerUiBackend> m_backend;
    int m_finished = 0;

    SignerManagerModule &manager() { return m_modules->signer_manager_module; }
    Intents::State &intents() { return m_modules->intents; }

    void start() {
        m_backend = std::make_unique<EvmSignerUiBackend>();
        m_backend->_logosCoreSetLogosModulesPtr_(m_modules.get());
        m_backend->_logosCoreSetUnloadFinished_([this] { ++m_finished; });
        m_backend->_logosCoreSetContext_({}, {}, {});
    }
    LogosShutdown unload() { return m_backend->_logosCoreAboutToUnload_(); }
    QString deliver(const QString &dispatch, const QString &intent, const QString &params) {
        return m_backend->deliver(dispatch, intent, params, QStringLiteral("probe_backend"));
    }
    int respondsTo(const QString &dispatch) const {
        int n = 0;
        for (const Intents::Respond &r : m_modules->intents.responds)
            n += r.dispatch == dispatch;
        return n;
    }
    QString answerTo(const QString &dispatch) const {
        for (const Intents::Respond &r : m_modules->intents.responds)
            if (r.dispatch == dispatch) return r.ok ? QStringLiteral("ok") : r.error;
        return QString();
    }
    // `handle` on screen, as the poll claims the head of the queue, and Approve armed.
    void shown(const QString &handle) {
        m_backend->refresh();
        QTRY_COMPARE(m_backend->renderedHandle(), handle);
        QTRY_VERIFY(m_backend->dwellElapsed());
    }

private slots:
    void init() {
        m_modules = std::make_unique<LogosModules>();
        m_finished = 0;
    }

    void cleanup() {
        m_backend.reset();
        m_modules.reset();
    }

    // The tests that deliver a request fill the queue after start(), so only the delivery puts it
    // on screen.

    // P1: deliver() said ok, and the host unloads before its queued step has run. Before, nothing
    // waited here yet, so the unload was synchronous and the answer could be lost.
    void anUnloadRightAfterDeliverWaitsForItsAnswer() {
        start();
        manager().requests = { { QStringLiteral("h1"), QStringLiteral("offered") } };
        QCOMPARE(deliver(QStringLiteral("d1"), kApprove, approveParams(QStringLiteral("h1"))), QStringLiteral("{\"ok\":true}"));
        QCOMPARE(unload(), LogosShutdown::Asynchronous);
        QCOMPARE(m_finished, 0);
        QTRY_COMPARE(m_finished, 1);
        QCOMPARE(respondsTo(QStringLiteral("d1")), 1);
        QCOMPARE(answerTo(QStringLiteral("d1")), QStringLiteral("failed"));
        QVERIFY2(!manager().calls.contains(QStringLiteral("acknowledge h1")), "put on screen while the app closes");
    }

    // P1: an answer sent before the unload is still waiting for intents_module's reply.
    void anUnloadWaitsForAnAnswerInFlight() {
        manager().wallets = { wallet(QStringLiteral("s1"), false) };
        intents().answers = { Intents::Answer::Held };
        start();
        deliver(QStringLiteral("d1"), kUnlock, unlockParams(QStringLiteral("s1")));
        QTRY_COMPARE(respondsTo(QStringLiteral("d1")), 1);
        QCOMPARE(answerTo(QStringLiteral("d1")), QStringLiteral("ok"));
        QCOMPARE(unload(), LogosShutdown::Asynchronous);
        QTest::qWait(100);
        QCOMPARE(m_finished, 0);
        QVERIFY(intents().release());
        QTRY_COMPARE(m_finished, 1);
        QCOMPARE(respondsTo(QStringLiteral("d1")), 1);
    }

    // P1: an answer whose first call failed waits to be sent again: the unload waits for the retry.
    void anUnloadWaitsForAnAnswersRetry() {
        manager().wallets = { wallet(QStringLiteral("s1"), false) };
        intents().answers = { Intents::Answer::CallFailed, Intents::Answer::Taken };
        start();
        deliver(QStringLiteral("d1"), kUnlock, unlockParams(QStringLiteral("s1")));
        QTRY_COMPARE(respondsTo(QStringLiteral("d1")), 1);
        QTest::qWait(50);
        QCOMPARE(unload(), LogosShutdown::Asynchronous);
        QCOMPARE(m_finished, 0);
        QTRY_COMPARE(respondsTo(QStringLiteral("d1")), 2);
        QTRY_COMPARE(m_finished, 1);
    }

    // P1: a delivery that comes during an asynchronous unload is answered, and waited for too.
    void aDeliveryDuringAnUnloadIsAnsweredAndWaitedFor() {
        manager().wallets = { wallet(QStringLiteral("s1"), true) };
        intents().answers = { Intents::Answer::Held, Intents::Answer::Held };
        start();
        manager().requests = { { QStringLiteral("h1"), QStringLiteral("offered") } };
        deliver(QStringLiteral("d1"), kApprove, approveParams(QStringLiteral("h1")));
        QTRY_COMPARE(m_backend->renderedHandle(), QStringLiteral("h1"));
        QCOMPARE(unload(), LogosShutdown::Asynchronous);
        QCOMPARE(answerTo(QStringLiteral("d1")), QStringLiteral("failed"));
        QCOMPARE(deliver(QStringLiteral("d2"), kUnlock, unlockParams(QStringLiteral("s1"))), QStringLiteral("{\"ok\":true}"));
        QTRY_COMPARE(respondsTo(QStringLiteral("d2")), 1);
        QCOMPARE(answerTo(QStringLiteral("d2")), QStringLiteral("cancelled"));
        QVERIFY(intents().release());
        QTest::qWait(100);
        QCOMPARE(m_finished, 0);
        QVERIFY(intents().release());
        QTRY_COMPARE(m_finished, 1);
    }

    // P1: an answer in flight, a request on screen, an Unlock sheet up and a delivery not taken yet:
    // each is answered once, and the unload finishes once, after the last reply.
    void severalDeliveriesAtUnloadAreEachAnsweredOnce() {
        manager().wallets = { wallet(QStringLiteral("s0"), false), wallet(QStringLiteral("s1"), true) };
        intents().answers = { Intents::Answer::Held, Intents::Answer::Held, Intents::Answer::Held,
                              Intents::Answer::Held };
        start();
        manager().requests = { { QStringLiteral("h1"), QStringLiteral("offered") },
                               { QStringLiteral("h2"), QStringLiteral("offered") } };
        deliver(QStringLiteral("d0"), kUnlock, unlockParams(QStringLiteral("s0")));
        QTRY_COMPARE(respondsTo(QStringLiteral("d0")), 1);
        deliver(QStringLiteral("d1"), kApprove, approveParams(QStringLiteral("h1")));
        QTRY_COMPARE(m_backend->renderedHandle(), QStringLiteral("h1"));
        deliver(QStringLiteral("d2"), kUnlock, unlockParams(QStringLiteral("s1")));
        QTRY_VERIFY(m_backend->unlockAskJson().contains(QStringLiteral("s1")));
        deliver(QStringLiteral("d3"), kApprove, approveParams(QStringLiteral("h2")));
        QCOMPARE(unload(), LogosShutdown::Asynchronous);
        QTRY_COMPARE(respondsTo(QStringLiteral("d3")), 1);
        QCOMPARE(answerTo(QStringLiteral("d0")), QStringLiteral("ok"));
        QCOMPARE(answerTo(QStringLiteral("d1")), QStringLiteral("failed"));
        QCOMPARE(answerTo(QStringLiteral("d2")), QStringLiteral("cancelled"));
        QCOMPARE(answerTo(QStringLiteral("d3")), QStringLiteral("failed"));
        for (int i = 0; i < 3; ++i) {
            QVERIFY(intents().release());
            QTest::qWait(50);
            QCOMPARE(m_finished, 0);
        }
        QVERIFY(intents().release());
        QTRY_COMPARE(m_finished, 1);
        QCOMPARE(intents().responds.size(), 4);
    }

    // Once the last answer's reply has come and unloadFinished() has run, the host may tear the
    // backend down before it acts on that: a delivery then is refused, not taken and lost.
    void aDeliveryAfterTheLastAnswerIsRefused() {
        manager().wallets = { wallet(QStringLiteral("s1"), false) };
        intents().answers = { Intents::Answer::Held };
        start();
        deliver(QStringLiteral("d1"), kUnlock, unlockParams(QStringLiteral("s1")));
        QTRY_COMPARE(respondsTo(QStringLiteral("d1")), 1);
        QCOMPARE(unload(), LogosShutdown::Asynchronous);
        QVERIFY(intents().release());
        QTRY_COMPARE(m_finished, 1);
        QCOMPARE(deliver(QStringLiteral("d2"), kUnlock, unlockParams(QStringLiteral("s1"))), QStringLiteral("{\"ok\":false}"));
        QTest::qWait(200);
        QCOMPARE(respondsTo(QStringLiteral("d2")), 0);
        QCOMPARE(m_finished, 1);
    }

    // The same after a Synchronous unload: nothing waits for an answer any more.
    void aDeliveryAfterASynchronousUnloadIsRefused() {
        manager().wallets = { wallet(QStringLiteral("s1"), false) };
        start();
        QCOMPARE(unload(), LogosShutdown::Synchronous);
        QCOMPARE(deliver(QStringLiteral("d1"), kUnlock, unlockParams(QStringLiteral("s1"))), QStringLiteral("{\"ok\":false}"));
        QTest::qWait(200);
        QCOMPARE(respondsTo(QStringLiteral("d1")), 0);
        QCOMPARE(m_finished, 0);
    }

    // N1: the host unloads while a delivery's own call to the manager waits. Before, the delivery
    // was put on screen after the unload had answered everything, and never answered.
    void anUnloadWhileAnApprovalIsLookedIntoAnswersIt() {
        start();
        manager().requests = { { QStringLiteral("h1"), QStringLiteral("offered") } };
        LogosShutdown shutdown = LogosShutdown::Synchronous;
        manager().during.insert(QStringLiteral("pending"), [&] { shutdown = unload(); });
        deliver(QStringLiteral("d1"), kApprove, approveParams(QStringLiteral("h1")));
        QTRY_COMPARE(respondsTo(QStringLiteral("d1")), 1);
        QCOMPARE(shutdown, LogosShutdown::Asynchronous);
        QCOMPARE(answerTo(QStringLiteral("d1")), QStringLiteral("failed"));
        QTRY_COMPARE(m_finished, 1);
        QVERIFY2(!manager().calls.contains(QStringLiteral("acknowledge h1")), "put on screen while the app closes");
    }

    void anUnloadWhileAnUnlockIsLookedIntoAnswersIt() {
        manager().wallets = { wallet(QStringLiteral("s1"), true) };
        start();
        LogosShutdown shutdown = LogosShutdown::Synchronous;
        manager().during.insert(QStringLiteral("wallet_settings"), [&] { shutdown = unload(); });
        deliver(QStringLiteral("d1"), kUnlock, unlockParams(QStringLiteral("s1")));
        QTRY_COMPARE(respondsTo(QStringLiteral("d1")), 1);
        QCOMPARE(shutdown, LogosShutdown::Asynchronous);
        QCOMPARE(answerTo(QStringLiteral("d1")), QStringLiteral("cancelled"));
        QTRY_COMPARE(m_finished, 1);
        QCOMPARE(m_backend->unlockAskJson(), QStringLiteral("{}"));
    }

    // P2b: once unloading, a manager event reads nothing and claims nothing.
    void eventsAfterTheUnloadStartNothing() {
        start();
        QCOMPARE(unload(), LogosShutdown::Synchronous);
        const int before = manager().calls.size();
        manager().offer(QStringLiteral("h2"));
        manager().settle(QStringLiteral("h9"), QStringLiteral("rejected"));
        QTest::qWait(200);
        QCOMPARE(manager().calls.mid(before), QStringList());
        QVERIFY(m_backend->renderedHandle().isEmpty());
    }

    // P2b: an approve whose call is under way when the unload begins starts nothing after it: its
    // refresh used to claim the next request in the queue while the app closed.
    void aDecisionUnderWayAtUnloadStartsNothingAfter() {
        manager().requests = { { QStringLiteral("h1"), QStringLiteral("offered") },
                               { QStringLiteral("h2"), QStringLiteral("offered") } };
        start();
        shown(QStringLiteral("h1"));
        manager().during.insert(QStringLiteral("approve"), [&] { unload(); });
        m_backend->approve(QStringLiteral("h1"), QStringLiteral("b-h1"), QString());
        QTest::qWait(200);
        QVERIFY2(!manager().calls.contains(QStringLiteral("acknowledge h2")), "claimed a request while the app closes");
        QVERIFY(m_backend->renderedHandle().isEmpty());
    }

    // P2: the request on screen settles while the queue is read. The reply still lists it; acted
    // on, it was claimed again and its refusal shown.
    void aQueueReadAcrossASettleIsNotActedOn() {
        manager().requests = { { QStringLiteral("h1"), QStringLiteral("offered") } };
        start();
        shown(QStringLiteral("h1"));
        const int acks = manager().count(QStringLiteral("acknowledge h1"));
        manager().during.insert(QStringLiteral("pending"),
                                [&] { manager().settle(QStringLiteral("h1"), QStringLiteral("approved")); });
        m_backend->refresh();
        QTest::qWait(200);
        QCOMPARE(manager().count(QStringLiteral("acknowledge h1")), acks);
        QVERIFY(m_backend->renderedHandle().isEmpty());
        QCOMPARE(m_backend->lastError(), QString());
        QCOMPARE(m_backend->pendingJson(), QStringLiteral("[]"));
    }

    // P2: a device takes the request on screen (approve) while the queue is read. The reply still
    // lists it as on screen; acted on, it read as the device's step having ended, so the request
    // was claimed again, refused, and taken off screen while the device signed.
    void aQueueReadAcrossADeviceApprovalDoesNotEndIt() {
        manager().requests = { { QStringLiteral("h1"), QStringLiteral("offered") } };
        manager().approveTo = QStringLiteral("signing");
        start();
        shown(QStringLiteral("h1"));
        const int acks = manager().count(QStringLiteral("acknowledge h1"));
        manager().during.insert(QStringLiteral("pending"), [&] {
            QVERIFY(m_backend->approve(QStringLiteral("h1"), QStringLiteral("b-h1"), QString()));
        });
        m_backend->refresh();
        QTest::qWait(200);
        QCOMPARE(manager().count(QStringLiteral("acknowledge h1")), acks);
        QCOMPARE(m_backend->renderedHandle(), QStringLiteral("h1"));
        QVERIFY(m_backend->renderedSigning());
        QCOMPARE(m_backend->lastError(), QString());
    }

    // Review 1: an approve still waiting for the manager at the unload. Its delivery used to be
    // answered `failed` at once, and the unload finished while the approve ran; now it is answered
    // with what the approve did, and the unload waits for that.
    void anUnloadDuringAnApproveAnswersWhatItDid() {
        start();
        manager().requests = { { QStringLiteral("h1"), QStringLiteral("offered") } };
        deliver(QStringLiteral("d1"), kApprove, approveParams(QStringLiteral("h1")));
        QTRY_COMPARE(m_backend->renderedHandle(), QStringLiteral("h1"));
        QTRY_VERIFY(m_backend->dwellElapsed());
        LogosShutdown shutdown = LogosShutdown::Synchronous;
        manager().during.insert(QStringLiteral("approve"), [&] {
            shutdown = unload();
            QTest::qWait(50);
            QCOMPARE(respondsTo(QStringLiteral("d1")), 0);
            QCOMPARE(m_finished, 0);
        });
        QVERIFY(m_backend->approve(QStringLiteral("h1"), QStringLiteral("b-h1"), QString()));
        QCOMPARE(shutdown, LogosShutdown::Asynchronous);
        QTRY_COMPARE(respondsTo(QStringLiteral("d1")), 1);
        QCOMPARE(answerTo(QStringLiteral("d1")), QStringLiteral("ok"));
        QTRY_COMPARE(m_finished, 1);
    }

    // Review 1: the unload while an Unlock sheet's step call waits: the device may yet unlock it,
    // so its ask hears `failed`. It heard `cancelled`, as no step showed yet.
    void anUnloadDuringAnUnlockStepAnswersFailed() {
        manager().wallets = { wallet(QStringLiteral("s1"), true) };
        manager().unlockReply = kDeviceStep;
        start();
        deliver(QStringLiteral("d1"), kUnlock, unlockParams(QStringLiteral("s1")));
        QTRY_VERIFY(m_backend->unlockAskJson().contains(QStringLiteral("s1")));
        manager().during.insert(QStringLiteral("unlock_wallet"), [&] { unload(); });
        m_backend->unlockWallet(QStringLiteral("s1"), QStringLiteral("w1"), QString(), QString(), QStringLiteral("{}"));
        QTRY_COMPARE(respondsTo(QStringLiteral("d1")), 1);
        QCOMPARE(answerTo(QStringLiteral("d1")), QStringLiteral("failed"));
        QTRY_COMPARE(m_finished, 1);
        QCOMPARE(manager().count(QStringLiteral("unlock_progress")), 0);
    }

    // Unlock's call got no answer (the manager may have started the device), then the unload: its
    // ask heard `cancelled`, as no step showed; it hears `failed`.
    void anUnansweredUnlockAtTheUnloadAnswersFailed() {
        manager().wallets = { wallet(QStringLiteral("s1"), true) };
        manager().unlockReply = QString();
        start();
        deliver(QStringLiteral("d1"), kUnlock, unlockParams(QStringLiteral("s1")));
        QTRY_VERIFY(m_backend->unlockAskJson().contains(QStringLiteral("s1")));
        QVERIFY(!m_backend->unlockWallet(QStringLiteral("s1"), QStringLiteral("w1"), QString(), QString(), QStringLiteral("{}")));
        unload();
        QTRY_COMPARE(respondsTo(QStringLiteral("d1")), 1);
        QCOMPARE(answerTo(QStringLiteral("d1")), QStringLiteral("failed"));
    }

    // The unload begins inside that call, and its answer waits for it.
    void anUnloadInsideAnUnansweredUnlockAnswersFailed() {
        manager().wallets = { wallet(QStringLiteral("s1"), true) };
        manager().unlockReply = QString();
        start();
        deliver(QStringLiteral("d1"), kUnlock, unlockParams(QStringLiteral("s1")));
        QTRY_VERIFY(m_backend->unlockAskJson().contains(QStringLiteral("s1")));
        manager().during.insert(QStringLiteral("unlock_wallet"), [&] {
            unload();
            QTest::qWait(50);
            QCOMPARE(respondsTo(QStringLiteral("d1")), 0);
        });
        QVERIFY(!m_backend->unlockWallet(QStringLiteral("s1"), QStringLiteral("w1"), QString(), QString(), QStringLiteral("{}")));
        QTRY_COMPARE(respondsTo(QStringLiteral("d1")), 1);
        QCOMPARE(answerTo(QStringLiteral("d1")), QStringLiteral("failed"));
        QTRY_COMPARE(m_finished, 1);
    }

    // A refusal after it says nothing of the unanswered call: still `failed`.
    void aRefusalAfterAnUnansweredUnlockKeepsItUnknown() {
        manager().wallets = { wallet(QStringLiteral("s1"), true) };
        manager().unlockReply = QString();
        start();
        deliver(QStringLiteral("d1"), kUnlock, unlockParams(QStringLiteral("s1")));
        QTRY_VERIFY(m_backend->unlockAskJson().contains(QStringLiteral("s1")));
        QVERIFY(!m_backend->unlockWallet(QStringLiteral("s1"), QStringLiteral("w1"), QString(), QString(), QStringLiteral("{}")));
        manager().unlockReply = QStringLiteral("{\"ok\":false,\"code\":\"wrong_secret\",\"error\":\"wrong password\"}");
        QVERIFY(!m_backend->unlockWallet(QStringLiteral("s1"), QStringLiteral("w1"), QString(), QString(), QStringLiteral("{}")));
        unload();
        QTRY_COMPARE(respondsTo(QStringLiteral("d1")), 1);
        QCOMPARE(answerTo(QStringLiteral("d1")), QStringLiteral("failed"));
    }

    // An unanswered call before the ask came up (from the Wallets view) isn't the ask's: with
    // nothing done while it is up, it hears `cancelled`.
    void anUnansweredUnlockBeforeTheAskIsNotItsOwn() {
        manager().wallets = { wallet(QStringLiteral("s1"), true) };
        manager().unlockReply = QString();
        start();
        QVERIFY(!m_backend->unlockWallet(QStringLiteral("s1"), QStringLiteral("w1"), QString(), QString(), QStringLiteral("{}")));
        deliver(QStringLiteral("d1"), kUnlock, unlockParams(QStringLiteral("s1")));
        QTRY_VERIFY(m_backend->unlockAskJson().contains(QStringLiteral("s1")));
        unload();
        QTRY_COMPARE(respondsTo(QStringLiteral("d1")), 1);
        QCOMPARE(answerTo(QStringLiteral("d1")), QStringLiteral("cancelled"));
    }

    // The same for the password typed again after the device answered.
    void anUnansweredPasswordRetryAtTheUnloadAnswersFailed() {
        manager().wallets = { wallet(QStringLiteral("s1"), true) };
        manager().unlockReply = kDeviceStep;
        manager().progressReply = QStringLiteral("{\"ok\":true,\"state\":\"needs_password\"}");
        start();
        deliver(QStringLiteral("d1"), kUnlock, unlockParams(QStringLiteral("s1")));
        QTRY_VERIFY(m_backend->unlockAskJson().contains(QStringLiteral("s1")));
        QVERIFY(m_backend->unlockWallet(QStringLiteral("s1"), QStringLiteral("w1"), QString(), QString(), QStringLiteral("{}")));
        QTRY_VERIFY(m_backend->unlockJson().contains(QStringLiteral("needs_password")));
        manager().unlockReply = QString();
        QVERIFY(!m_backend->retryUnlock(QStringLiteral("{}")));
        unload();
        QTRY_COMPARE(respondsTo(QStringLiteral("d1")), 1);
        QCOMPARE(answerTo(QStringLiteral("d1")), QStringLiteral("failed"));
    }

    // Review 7: an answer whose reply never comes. The unload waited for it past the host's 10 s
    // grace; it now finishes at 9 s with it still out.
    void anUnloadEndsInsideTheHostsGrace() {
        manager().wallets = { wallet(QStringLiteral("s1"), false) };
        intents().answers = { Intents::Answer::Held };
        start();
        deliver(QStringLiteral("d1"), kUnlock, unlockParams(QStringLiteral("s1")));
        QTRY_COMPARE(respondsTo(QStringLiteral("d1")), 1);
        QElapsedTimer t;
        t.start();
        QCOMPARE(unload(), LogosShutdown::Asynchronous);
        QTRY_COMPARE_WITH_TIMEOUT(m_finished, 1, 9800);
        QVERIFY2(t.elapsed() >= 8500 && t.elapsed() < 10000, qPrintable(QString::number(t.elapsed())));
        QCOMPARE(deliver(QStringLiteral("d2"), kUnlock, unlockParams(QStringLiteral("s1"))), QStringLiteral("{\"ok\":false}"));
    }

    // Review 7: a decision call that hasn't returned by 7 s: what waits is answered with what is
    // known then, inside the grace, and the unload ends once the call returns.
    void aDecisionStillRunningLateInTheUnloadIsAnsweredFailed() {
        start();
        manager().requests = { { QStringLiteral("h1"), QStringLiteral("offered") } };
        deliver(QStringLiteral("d1"), kApprove, approveParams(QStringLiteral("h1")));
        QTRY_COMPARE(m_backend->renderedHandle(), QStringLiteral("h1"));
        QTRY_VERIFY(m_backend->dwellElapsed());
        QElapsedTimer t;
        manager().during.insert(QStringLiteral("approve"), [&] {
            t.start();
            unload();
            QTRY_COMPARE_WITH_TIMEOUT(respondsTo(QStringLiteral("d1")), 1, 7600);
            QCOMPARE(answerTo(QStringLiteral("d1")), QStringLiteral("failed"));
            QCOMPARE(m_finished, 0);
        });
        m_backend->approve(QStringLiteral("h1"), QStringLiteral("b-h1"), QString());
        // Finished as the call returned, not at the 9 s deadline.
        QTRY_COMPARE_WITH_TIMEOUT(m_finished, 1, 500);
        QVERIFY2(t.elapsed() < 8500, qPrintable(QString::number(t.elapsed())));
        QCOMPARE(respondsTo(QStringLiteral("d1")), 1);
    }

    // Review 1, again: a delivery whose own call to the manager outlasts 7 s at the unload. The
    // 7 s answers missed it, and it was answered after the unload had finished.
    void aDeliveryLookedIntoPastSevenSecondsIsAnsweredInTime() {
        start();
        manager().requests = { { QStringLiteral("h1"), QStringLiteral("offered") } };
        QElapsedTimer t;
        manager().during.insert(QStringLiteral("pending"), [&] {
            t.start();
            unload();
            QTRY_COMPARE_WITH_TIMEOUT(respondsTo(QStringLiteral("d1")), 1, 7600);
            QCOMPARE(answerTo(QStringLiteral("d1")), QStringLiteral("failed"));
            QVERIFY2(t.elapsed() < 8000, qPrintable(QString::number(t.elapsed())));
        });
        deliver(QStringLiteral("d1"), kApprove, approveParams(QStringLiteral("h1")));
        QTRY_COMPARE_WITH_TIMEOUT(m_finished, 1, 9000);
        QTest::qWait(100);
        QCOMPARE(respondsTo(QStringLiteral("d1")), 1);
        QVERIFY2(!manager().calls.contains(QStringLiteral("acknowledge h1")), "put on screen while the app closes");
    }

    // Review 1: a step whose call to the manager is still out at 7 s: its Unlock ask hears
    // `failed`, as the step may yet unlock the wallet.
    void anUnlockStepStillOutLateInTheUnloadAnswersFailed() {
        manager().wallets = { wallet(QStringLiteral("s1"), true) };
        start();
        deliver(QStringLiteral("d1"), kUnlock, unlockParams(QStringLiteral("s1")));
        QTRY_VERIFY(m_backend->unlockAskJson().contains(QStringLiteral("s1")));
        manager().during.insert(QStringLiteral("unlock_wallet"), [&] {
            unload();
            QTRY_COMPARE_WITH_TIMEOUT(respondsTo(QStringLiteral("d1")), 1, 7600);
            QCOMPARE(answerTo(QStringLiteral("d1")), QStringLiteral("failed"));
        });
        m_backend->unlockWallet(QStringLiteral("s1"), QStringLiteral("w1"), QString(), QString(), QStringLiteral("{}"));
        QTRY_COMPARE_WITH_TIMEOUT(m_finished, 1, 2000);
        QCOMPARE(respondsTo(QStringLiteral("d1")), 1);
    }

    // Review 2: an approve whose reply was lost (the manager signed it all the same), then Back.
    // Its app heard `cancelled`; it hears `failed`, as whether it was signed isn't known.
    void backAfterAnUnansweredApproveAnswersFailed() {
        start();
        manager().requests = { { QStringLiteral("h1"), QStringLiteral("offered") } };
        manager().approveLost = true;
        deliver(QStringLiteral("d1"), kApprove, approveParams(QStringLiteral("h1")));
        QTRY_COMPARE(m_backend->renderedHandle(), QStringLiteral("h1"));
        QTRY_VERIFY(m_backend->dwellElapsed());
        QVERIFY(!m_backend->approve(QStringLiteral("h1"), QStringLiteral("b-h1"), QString()));
        QVERIFY(m_backend->approveUnknown());
        m_backend->dismiss();
        QTRY_COMPARE(respondsTo(QStringLiteral("d1")), 1);
        QCOMPARE(answerTo(QStringLiteral("d1")), QStringLiteral("failed"));
    }

    // Review 2: the same, but another request delivered takes the screen.
    void aRequestDisplacingAnUnansweredApproveAnswersItFailed() {
        start();
        manager().requests = { { QStringLiteral("h1"), QStringLiteral("offered") } };
        manager().approveLost = true;
        deliver(QStringLiteral("d1"), kApprove, approveParams(QStringLiteral("h1")));
        QTRY_COMPARE(m_backend->renderedHandle(), QStringLiteral("h1"));
        QTRY_VERIFY(m_backend->dwellElapsed());
        QVERIFY(!m_backend->approve(QStringLiteral("h1"), QStringLiteral("b-h1"), QString()));
        manager().requests.append({ QStringLiteral("h2"), QStringLiteral("offered") });
        deliver(QStringLiteral("d2"), kApprove, approveParams(QStringLiteral("h2")));
        QTRY_COMPARE(m_backend->renderedHandle(), QStringLiteral("h2"));
        QTRY_COMPARE(respondsTo(QStringLiteral("d1")), 1);
        QCOMPARE(answerTo(QStringLiteral("d1")), QStringLiteral("failed"));
    }

    // Review 3: two live asks for one request. The second used to drop the first unanswered; both
    // hear the outcome now.
    void twoAsksForOneRequestBothHearItsOutcome() {
        start();
        manager().requests = { { QStringLiteral("h1"), QStringLiteral("offered") } };
        deliver(QStringLiteral("d1"), kApprove, approveParams(QStringLiteral("h1")));
        QTRY_COMPARE(m_backend->renderedHandle(), QStringLiteral("h1"));
        deliver(QStringLiteral("d2"), kApprove, approveParams(QStringLiteral("h1")));
        QTest::qWait(50);
        QTRY_VERIFY(m_backend->dwellElapsed());
        QVERIFY(m_backend->approve(QStringLiteral("h1"), QStringLiteral("b-h1"), QString()));
        manager().settle(QStringLiteral("h1"), QStringLiteral("approved"));
        QTRY_COMPARE(respondsTo(QStringLiteral("d2")), 1);
        QTRY_COMPARE(respondsTo(QStringLiteral("d1")), 1);
        QCOMPARE(answerTo(QStringLiteral("d1")), QStringLiteral("ok"));
        QCOMPARE(answerTo(QStringLiteral("d2")), QStringLiteral("ok"));
    }

    // Review 4: new keys are made while a poll's wallet read is out, so the read after them is
    // skipped and the old read lists the old generation. A repeat from it made keys again.
    void newKeysAreMadeOnceWhileAReadListsTheOldGeneration() {
        manager().wallets = { wallet(QStringLiteral("s1"), false, 4) };
        start();
        manager().during.insert(QStringLiteral("change_keys"),
                                [&] { manager().wallets = { wallet(QStringLiteral("s1"), false, 5) }; });
        manager().during.insert(QStringLiteral("wallet_settings"), [&] {
            QVERIFY(m_backend->changeKeys(QStringLiteral("s1"), false, QString(), QString(), QStringLiteral("{}"), 4));
        });
        m_backend->refreshWallets();
        QVERIFY(m_backend->walletsJson().contains(QStringLiteral("\"generation\":4")));
        QVERIFY(m_backend->changeKeys(QStringLiteral("s1"), false, QString(), QString(), QStringLiteral("{}"), 4));
        QCOMPARE(manager().count(QStringLiteral("change_keys")), 1);
        // A read after them lists generation 5: keys from it are new keys.
        m_backend->refreshWallets();
        QVERIFY(m_backend->changeKeys(QStringLiteral("s1"), false, QString(), QString(), QStringLiteral("{}"), 5));
        QCOMPARE(manager().count(QStringLiteral("change_keys")), 2);
    }

    // Review 4: no answer to new keys (the manager made them) and no read since: the repeat waits
    // for a read. A refusal, by contrast, can be tried again at once.
    void newKeysWithNoAnswerAreNotAskedAgainUntilARead() {
        manager().wallets = { wallet(QStringLiteral("s1"), false, 4) };
        start();
        manager().changeKeysReply = QString();
        manager().walletsFail = true;
        QVERIFY(!m_backend->changeKeys(QStringLiteral("s1"), false, QString(), QString(), QStringLiteral("{}"), 4));
        QVERIFY(m_backend->changeKeys(QStringLiteral("s1"), false, QString(), QString(), QStringLiteral("{}"), 4));
        QCOMPARE(manager().count(QStringLiteral("change_keys")), 1);
        // A read says the manager didn't make them: asked again, they are made.
        manager().walletsFail = false;
        manager().changeKeysReply = fake::json({ { QStringLiteral("ok"), false }, { QStringLiteral("code"), QStringLiteral("wrong_secret") },
                                                 { QStringLiteral("error"), QStringLiteral("wrong password") } });
        m_backend->refreshWallets();
        QVERIFY(!m_backend->changeKeys(QStringLiteral("s1"), false, QString(), QString(), QStringLiteral("{}"), 4));
        QVERIFY(!m_backend->changeKeys(QStringLiteral("s1"), false, QString(), QString(), QStringLiteral("{}"), 4));
        QCOMPARE(manager().count(QStringLiteral("change_keys")), 3);
    }

    // Review 5: a delivery held behind an approve when intents_module restarts. It was taken
    // after, and its request's settle answered a dispatch that no longer exists.
    void aDeliveryHeldAcrossAnIntentsRestartIsDropped() {
        start();
        intents().armed(1);
        manager().requests = { { QStringLiteral("h1"), QStringLiteral("offered") },
                               { QStringLiteral("h2"), QStringLiteral("offered") } };
        shown(QStringLiteral("h1"));
        manager().during.insert(QStringLiteral("approve"), [&] {
            deliver(QStringLiteral("d2"), kApprove, approveParams(QStringLiteral("h2")));
            QTest::qWait(50);
            intents().armed(2);
            QTest::qWait(50);
        });
        QVERIFY(m_backend->approve(QStringLiteral("h1"), QStringLiteral("b-h1"), QString()));
        QTest::qWait(100);
        manager().settle(QStringLiteral("h2"), QStringLiteral("approved"));
        QTest::qWait(200);
        QCOMPARE(respondsTo(QStringLiteral("d2")), 0);
        QCOMPARE(unload(), LogosShutdown::Synchronous);
    }

    // Review 5: a delivery whose manager call is out when intents_module restarts isn't put on
    // screen for an ask that is gone.
    void aDeliveryLookedIntoAcrossAnIntentsRestartIsDropped() {
        start();
        intents().armed(1);
        manager().requests = { { QStringLiteral("h1"), QStringLiteral("offered") } };
        manager().during.insert(QStringLiteral("pending"), [&] {
            intents().armed(2);
            QTest::qWait(50);
        });
        deliver(QStringLiteral("d1"), kApprove, approveParams(QStringLiteral("h1")));
        QTest::qWait(150);
        QVERIFY2(!manager().calls.contains(QStringLiteral("acknowledge h1")), "put on screen for an ask that is gone");
        QCOMPARE(respondsTo(QStringLiteral("d1")), 0);
        QCOMPARE(unload(), LogosShutdown::Synchronous);
    }

    // Review 5: an answer waiting to be sent again when intents_module restarts isn't sent.
    void anAnswersRetryAcrossAnIntentsRestartIsNotSent() {
        manager().wallets = { wallet(QStringLiteral("s1"), false) };
        intents().answers = { Intents::Answer::CallFailed };
        start();
        intents().armed(1);
        deliver(QStringLiteral("d1"), kUnlock, unlockParams(QStringLiteral("s1")));
        QTRY_COMPARE(respondsTo(QStringLiteral("d1")), 1);
        intents().armed(2);
        QTest::qWait(1500);
        QCOMPARE(respondsTo(QStringLiteral("d1")), 1);
        QCOMPARE(unload(), LogosShutdown::Synchronous);
    }

    // Review 5: a restart reports the loss, then the new generation. A delivery from the new
    // intents_module between the two was dropped by the second.
    void aDeliveryBetweenALossAndTheNewGenerationIsKept() {
        start();
        intents().armed(1);
        intents().lost();
        QTest::qWait(50);
        manager().requests = { { QStringLiteral("h1"), QStringLiteral("offered") } };
        deliver(QStringLiteral("d1"), kApprove, approveParams(QStringLiteral("h1")));
        intents().armed(2);
        QTRY_COMPARE(m_backend->renderedHandle(), QStringLiteral("h1"));
        QTest::qWait(50);
        manager().settle(QStringLiteral("h1"), QStringLiteral("approved"));
        QTRY_COMPARE(respondsTo(QStringLiteral("d1")), 1);
        QCOMPARE(answerTo(QStringLiteral("d1")), QStringLiteral("ok"));
    }

    // Review 2, nested: Approve runs inside the call that claims another delivered request, and
    // gets no answer. The displaced request's app heard `cancelled`, read before the call.
    void anApproveInsideADisplacingClaimIsAnsweredWithItsOutcome() {
        start();
        manager().requests = { { QStringLiteral("h1"), QStringLiteral("offered") } };
        manager().approveLost = true;
        deliver(QStringLiteral("d1"), kApprove, approveParams(QStringLiteral("h1")));
        QTRY_COMPARE(m_backend->renderedHandle(), QStringLiteral("h1"));
        QTRY_VERIFY(m_backend->dwellElapsed());
        manager().requests.append({ QStringLiteral("h2"), QStringLiteral("offered") });
        manager().during.insert(QStringLiteral("acknowledge"), [&] {
            QVERIFY(!m_backend->approve(QStringLiteral("h1"), QStringLiteral("b-h1"), QString()));
        });
        deliver(QStringLiteral("d2"), kApprove, approveParams(QStringLiteral("h2")));
        QTRY_COMPARE(m_backend->renderedHandle(), QStringLiteral("h2"));
        QTRY_COMPARE(respondsTo(QStringLiteral("d1")), 1);
        QCOMPARE(answerTo(QStringLiteral("d1")), QStringLiteral("failed"));
    }

    // Review 6: Cancel on an Unlock sheet once the app is closing reaches no manager.
    void cancelUnlockDuringTheUnloadCallsNothing() {
        manager().wallets = { wallet(QStringLiteral("s1"), true) };
        manager().unlockReply = kDeviceStep;
        start();
        QVERIFY(m_backend->unlockWallet(QStringLiteral("s1"), QStringLiteral("w1"), QString(), QString(), QStringLiteral("{}")));
        QVERIFY(m_backend->unlockJson().contains(QStringLiteral("u1")));
        unload();
        QVERIFY(!m_backend->cancelUnlock());
        QCOMPARE(manager().count(QStringLiteral("cancel_unlock")), 0);
    }

    // Review 6: the unload begins while the roster is read: the opens aren't read after it.
    void anUnloadDuringTheRosterReadReadsNoMore() {
        start();
        manager().during.insert(QStringLiteral("roster"), [&] { unload(); });
        const int before = manager().count(QStringLiteral("access_requests"));
        m_backend->refreshWallets();
        QCOMPARE(manager().count(QStringLiteral("access_requests")), before);
    }
};

QTEST_GUILESS_MAIN(LifecycleTest)
#include "lifecycle_test.moc"

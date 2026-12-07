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
QJsonObject wallet(const QString &seed, bool locked)
{
    return QJsonObject{ { QStringLiteral("seed"), seed }, { QStringLiteral("locked"), locked } };
}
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
};

QTEST_GUILESS_MAIN(LifecycleTest)
#include "lifecycle_test.moc"

#pragma once

#include "rep_signer_intent_probe_source.h"
#include "logos_module_context.h"

#include <QString>
#include <QVector>

// Asks intents_module for intents, as itself, and publishes each outcome. Sets up
// what those intents name, as itself: the keystore's custodian, a requester of the manager.
class SignerIntentProbeBackend : public SignerIntentProbeSimpleSource,
                                   public LogosModuleContext
{
public:
    void ask(QString intent, QString paramsJson) override;
    void withdraw(int ask) override;
    void call(QString method, QString argJson) override;

protected:
    void onContextReady() override;

private:
    struct Ask {
        QString handle;
        QString receipt;
        QString outcome;
    };
    void fetchResult(const QString& handle);
    void setOutcomeOf(int ask, const QString& outcome);

    QVector<Ask> m_asks;
};

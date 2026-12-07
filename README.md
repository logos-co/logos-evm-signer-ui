# logos-evm-signer-ui

The signing approval surface for the Logos EVM wallet.

Many modules may **request** a signature. Only this plugin may **approve** one:
[`signer_manager_module`](https://github.com/logos-co/logos-signer-manager-module)
refuses `acknowledge`/`approve`/`reject` to every other caller, and has the
account's signer (`keystore_module` for keys kept in files) sign once it approves.

It is also where wallets are unlocked. A wallet, a seed whichever signers hold it, is unlocked
here once per session for every app: by its device, a password, or both, as its rule says. The
Wallets tab keeps each wallet's names, rule and named passwords, locks it, and gives it new keys.
An app that needs a locked wallet raises `wallets.unlock`, and an app's request to open a wallet is
shown beside it for the person's consent. See `docs/specs.md`.

It is wallet-agnostic by construction — its only REQUIRED dependency is
`signer_manager_module`, so it has no client for any wallet, chain or RPC module
and cannot be told what an intent means. It renders the lines the manager
authored, verbatim, and takes what the account's signer asks for: the account's password, a
card's PIN, or nothing for a device that asks the person itself. It never unlocks an account
for signing itself; a request inside an unlock a custodian granted takes no password.

It does ask one other module, optionally. `token_list_module` can say what the
address being signed to is called and how its amounts scale, and those lines
appear under the decoder's own reading of the same leg. They are a **NAME, not a
check of the code**: they cannot move the decoder's tiers, they say which list
answered — anyone who can add a custom token can put a friendly symbol on a
hostile address — and they are simply absent when no token list is loaded, which
is the ordinary case on a signing device.

Until the QR signer is released, `qr_scanner_module` is not a dependency: a QR
wallet's request shows in the scanner's own window, not on this sheet.

See `docs/specs.md` for what the approver identity does and does not assert, and for the
intents: `wallets.unlock` and `evm.signing.approve`, which the backend
(`evm_signer_ui_backend`) answers through `intents_module`.

## Testing

```bash
nix run .#ui-tests      # tests/*.mjs in Basecamp's standalone mode, beside tests/fixtures/intent-probe,
                        # which asks for the Signer's intents and sets up wallets, requests and a
                        # mock device's signature. approval-guards.mjs and settle-unseen.mjs stop
                        # or kill the signer manager's process, so they run on Linux only.
sys=$(nix eval --impure --raw --expr builtins.currentSystem)
nix build .#checks.$sys.intent-provider   # the backend takes deliveries
nix build .#checks.$sys.intent-answer     # tests/intent_answer_test.cpp: answers sent until taken
nix build .#checks.$sys.backend-tests     # tests/backend: the backend against a fake SDK: what an unload
                                          # waits for and answers, and its deadline; a queue read across
                                          # a change; repeated asks, lost replies, an intents restart
nix build .#checks.$sys.dev-deps          # the dev runners install keystore_module and the mock device
doctests/run_view_probe.sh   # the view against a fake backend, every doctests/probe_*.qml
c++ -std=c++17 -Isrc src/sheet_lines.cpp tests/sheet_lines_test.cpp -o sheet_lines_test && ./sheet_lines_test
c++ -std=c++17 -Isrc tests/intent_answer_test.cpp -o intent_answer_test && ./intent_answer_test
```

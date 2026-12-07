# evm_signer_ui — specification

## What this plugin is

The single approval surface for `signer_manager_module`. Any number of modules
may call `request_approval`; only the manager's configured **approver** may
`acknowledge`, `approve` or `reject`, enforced by the manager on the platform
caller identity. The manager then has the account's signer sign: `keystore_module`
for keys kept in files, and it alone may ask the keystore to.

## Where the approver name comes from

The manager holds a **set** of approver names, a set of custodian names and the
list of signers it asks, so a terminal signer can approve *alongside* this plugin
rather than by displacing it. `signer_manager_module.configure({"approvers": […],
"custodians": […], "signers": […]})` sets them: each key takes a list of module
names, or a bare name where one is the whole answer. The call is **total**, not a
patch — a role the document does not name is held by nobody, so anything
configuring the custodians must restate the approvers and the signers in the same
call or strip them. Until something calls it the built-in defaults stand, and
this plugin's backend is one of them: `evm_signer_ui_backend` approves, the keys app
opens and unlocks accounts, `keystore_module` signs.

## What the approver role denotes

> `evm_signer_ui_backend` as the configured approver names a **plugin package**,
> not a person and not a process. The package's backend runs as the core module
> `evm_signer_ui_backend` (`"backend": "module"`), restricted to this app's view,
> and it makes every manager call, so a callee resolves it to
> `module:evm_signer_ui_backend`. The view, `evm_signer_ui`, is refused like any
> other caller. What the role asserts is that **the operator designated this
> package as the code permitted to approve**. It does not assert that a human saw
> anything, and no token check can make it.
>
> A signer manager up to 0.2.1 names `evm_signer_ui` instead, so it refuses the
> backend every approver call: the Signer says it is not the approver, shows no
> request and no wallet, and answers both of its intents `bad_request`.
>
> And the operator is whoever called `configure` first: the call is ungated for
> now, so the role records an honest deployer's policy rather than enforcing one
> against a hostile co-resident module.

## What the split buys, and what it does not

**Buys.** No wallet — not its QML, not its backend (`eth_wallet_backend`), not the
requester `tx_sender_module`, not `eth_rpc_module`, not `railgun_module` — ever receives the vault password or
the render text, and none of them can produce a signature. A wallet's blast
radius is "can ask, and can broadcast what it is given."

**Does not buy.** In Basecamp this plugin's QML and every other plugin's QML run
in the **same process**. Each gets its own engine and sandbox, but one address
space holds both. This is a **code-authority boundary enforced by the manager's
caller check, not a process boundary** between requester and approver. Anyone
expecting the latter will be wrong.

## The surface

- **Header:** the "Signer" title with an info button ("What the Signer does"), the subtitle
  "Signing requests and wallets", and **Lock all**, so a global action is reachable from every tab.
  "Connecting…" shows while the backend comes up. There is no Refresh: the backend polls every
  second (`kPollMs`) and refreshes on every manager event, so the view keeps itself current. If the
  poll goes, a refresh has to come back. One read runs at a time, and a reply read while the
  backend changed the queue (a request shown, decided, signing or settled) is dropped and the
  queue read again: acted on, it would claim a settled request again or end a device's signing.
- **Tabs:** Requests · Wallets · Passwords. The Wallets and Passwords columns are capped at 560 and
  centred, as in the Keycard app.
- **Status line:** the top of the Requests tab shows the backend's `statusText` only when it says
  something the person waits for: an approval's outcome ("Approved — 3 items signed", which the
  backend holds past the next poll), a device at work, or the manager out of reach. The routine
  "Ready", "Nothing to approve" and "N waiting" stay hidden, since the tab count and the queue say
  them.
- **Empty states:** an empty tab shows `EmptyState` (a centred title, one line of explanation and
  an optional button) instead of a stray line: "No signing requests", "No wallets yet", "No
  passwords yet".
- **Sheets:** Unlock, Rule / New keys and Password sheets share one shape: a bold title, one line
  that says what the action does, the inputs, then Cancel and one primary action.
- **App icon:** `src/icons/signer.png` is full-bleed (256×256, opaque to the edges, the keyhole on
  black as on the Keycard tile), and Basecamp masks it to the tile shape.

## Rendering rules

- `renderLines` come from `signer_manager_module.acknowledge` and are displayed
  **verbatim**. The backend may not reformat, elide, truncate or re-order them,
  and the view may not derive display text from anything else.
- Every text item in the request region sets `textFormat: Text.PlainText`.
  `LogosText` is a bare `Text` with no `textFormat`, i.e. Qt's `AutoText` HTML
  autodetection, so a line containing markup would otherwise render as markup.
- Sanitisation is the **manager's** job, not the view's. It is the only party
  that parsed the intent and the only one that can tell requester-supplied text
  from its own.

## Who asked

Section 1 names the requester by the id `acknowledge` gives as `requester`: the caller's module
name, as the platform identified it ("Requested by: bitcoin_wallet_core_module"). Nothing in the
heading comes from the request: the requester's `purpose` stays in the section's body.

## Section 3 for a Bitcoin request

The decoder reads EVM calls only. For a Bitcoin request the backend adds up section 2's own lines
instead: what goes back to this wallet (which the manager checked), what is paid out, the fee and
the inputs. The first line says where the figures came from, the second what the send does:

```
Interpreted: Bitcoin — section 2's own figures, added up on this device
  Everything comes back to this wallet; you pay only the 141-sat fee.
```

or `Sends 0.00003000 BTC to an address not shown to be this wallet's; 0.00363024 BTC comes back to
this wallet; fee 141 sats.` "Not shown to be this wallet's" is all the manager's lines say of a
payment: it proves only the outputs the PSBT claims for this wallet. A line the backend does not
know, or figures that do not add up to the inputs, give one line instead: section 2 is the signer
manager's whole reading of this Bitcoin transaction.

## The dwell

Approve arms 500 ms after the sheet is shown, held in C++ so a QML-side edit
cannot shorten it, and re-checked in the backend before the password is used.

This defends against a click already in flight when the sheet appeared. It is
**not** protection against code that can drive the QML directly — anything
running inside the shell process can wait 500 ms. Stated here rather than
implied.

## Who signs, and what approving takes

`acknowledge` names the account's signer, what it asks for (`password`, `pin`, or `nothing` for a
device that asks the person itself) and whether an unlock covers the request. The sheet says so
in one line, naming the signer as "Sign with" below does, and by its module id only when the
manager doesn't list it: `Signs with: This device (Keystore) — asks for the account's password`,
`— no password needed for this request`, `— confirm on the device when it asks`, or `— asks for
the card's PIN`. `evm_signer_cli`'s `signer:` line keeps the module id.

When several signers hold the account (the keystore, a Keycard in a reader, a Keycard Shell over
USB, a QR wallet), the line becomes "Sign with": one row per signer, in the manager's order.
- Each row says whether the signer is ready, connected or not connected, and how it signs: by
  password or PIN, on the device, or with codes shown here. A QR wallet is never called
  connected: it needs no connection.
- The person may choose any signer that can take the request. `chooseSigner` tells the manager,
  whose answer, not the click, says who signs. The request and its commitment stay the same, so
  there is no second reading. Only the secret below changes, and a typed one is cleared.
- A row that can't be chosen says why: not connected, or the manager's reason it can't take this
  request, such as a bare digest on a device that shows what it signs.
- When the manager announces that accounts changed, the rows are read again (`approval_signers`).
  At Approve, a chosen device that went away, or a default that moved, is the manager's own
  message, never "check the password". The request stays on screen, and so does the message,
  until that signer is back, another one is chosen, an approval goes through, or the request
  leaves. The queue poll clears only an error it set itself.

The password field shows only when a secret is needed, and Approve then sends an empty one. The
manager decides: an approval with no secret signs only inside an unlock that still covers the
requester, so a stale view cannot sign anything the person did not unlock. From Approve's click
until its call answers, Approve, Reject and Back are off, and the backend takes a repeated
approve as the first one, changing nothing. Should that answer never come (the backend went away),
they come back once another request is on screen, the backend is ready again, or 70 s have passed.
A request delivered while approve's call waits for the manager waits until that call has returned:
the call waits in a nested event loop, where the delivery would otherwise take this request's
place, and its app would hear `cancelled` while it is signed. An approval a device is still working on keeps the
sheet up, reading "Confirm on the signing device", with Approve, Reject and Back disabled and a
line saying the request stays until the device answers; the backend refuses to reject or put it
off then too. A request the manager lists as signing, though no approve here said so (its call
timed out after the manager took it), is shown as signing from the next poll on. So an app that
asked doesn't hear `cancelled` for a request its device may still sign. An approve whose call gets
no answer at all says it isn't known whether it went through (`approveUnknown`), never to check
the password: the request leaves the screen if it was approved, and can be approved again if it
stays. Put off with **Back** then, or taken off screen by another request, its app hears `failed`,
not `cancelled`: the manager may have signed it.
The manager's settle event ends it, and the app hears what happened. A device step that
ends without a signature (its job failed, or what it returned didn't check out) puts the request
back on screen with the manager's reason, to approve again. Should that event not
arrive (the manager restarted, or the subscription was lost), the request leaves the screen once
the manager has stopped listing it for five seconds: its app hears `ok` or `cancelled` when the
person decided here, else `failed`, as the outcome isn't known.

Not while the QR signer is unreleased: `qr_scanner_module` is not a dependency then, so no claim
is held and a QR wallet's request shows in the scanner's own window. With the dependency back, a
QR wallet's request (signer `qr_signer_module`) is drawn here instead of in a window of the
scanner's:
- While it is on screen, the backend holds `qr_scanner_module`'s presenter claim. That module is an
  optional dependency, and the core naming this app as the caller is what lets it draw sessions.
  The wallet's session then starts with no window.
- Once approved, `qrJson` and `qrFramesJson` carry what the scanner's `presenter_view` answers.
  The sheet draws the codes in turn, dark on white with their quiet zone, under the hint and a
  button for the next step ("Scan the answer", then "Show the request again"). While the camera
  reads, it says whether a code is in view and how many parts are read. No picture comes here.
- Cancel ends the wallet's session, which ends the request. So does Back, rather than leave the
  camera waiting; it is the one Back allowed while a request is signing, and the settle event
  tells the app how it ended.
- A session that started in the scanner's window before this app held the claim stays there, and
  the sheet says so.
- The claim is let go when the request settles, however it settles, or leaves the screen.

What was signed **without** being shown — inside an unlock the person granted that way, for
named apps only — is listed under "Signed without asking", refreshed when the manager announces
one.

## Wallets: unlocked here, once per session

A wallet is a seed, whichever signers hold it: the keystore, a Keycard, a Shell, a QR wallet. Its
data in every module is encrypted under keys the signer manager derives from that seed's key, and
the person unlocks it here, once, for every app, until they lock it or quit. The **Wallets** tab
lists every wallet from the manager's `wallet_settings`: its public name, and its private name
once unlocked; its holders; how it unlocks; its accounts once unlocked (from `roster`, by
`seed`); and the apps waiting to open it (`access_requests`, by `seed`).

The Signer is **read-only about the wallets themselves** (decided 2026-11-24): a wallet is renamed
or removed only in the app that holds it (Keys, Keycard, QR Wallets), and each card says which
("Rename or remove it in the Keycard app."). Device setup stays there too. Here a wallet is only
unlocked, locked, given its rule and given new keys.

Each wallet is [logos-account-kit](https://github.com/logos-co/logos-account-kit)'s
`WalletCard`, as in the Keycard and Keys apps. `qml/accountkit` is the kit at the commit its
`VERSION` names, byte for byte (CI runs the kit's `scripts/check.sh`), so anything Signer-specific
lives in `WalletsView.qml` and the card's properties, never in the vendored folder:
- its **Wallet ID** is the master fingerprint its accounts carry (`wallet.fingerprint`), with the
  seed in its tooltip;
- each account row shows its name (an unnamed one by family and number, "Bitcoin 0"), a Bitcoin
  account's script type and network as tags, its derivation path, and its address: an EVM
  account's own, or a Bitcoin account's first receiving address (0/0), from the roster's
  `firstAddress`;
- a locked wallet shows neither, since its accounts aren't in `roster` until it unlocks; a lock
  glyph sits before its name and **Unlock** is its primary action. Only "Always unlocked" is
  printed as a state, since nothing else shows it;
- the Signer passes no edit or trash icon and no rename action, so neither the card nor its rows
  offer to rename or remove.

- **The Unlock sheet** is titled with the wallet's name and says what unlocking does: the
  accounts become available for apps to ask for, and each request needs the person's approval
  unless they've given that app an allowance. It
  offers the wallet's ways in and asks for what the chosen one takes:
  - which holder to ask when it takes the device;
  - the card's PIN, or the keystore's password;
  - nothing for a Shell, which asks the person itself;
  - a QR round trip drawn here, as for signing;
  - each named password, by the name the person gave it.

  With one way in, a line names it ("Unlocks with the device and the password “Home”.") unless
  it is the device alone, which the holder row already names; so a way that takes a password keeps
  that password's name on screen once its field is typed into.

  `unlock_wallet` either settles at once or starts a device step, which `unlock_progress`
  follows. When the device answered but a password didn't match, the sheet asks for the password
  again without the device (`retryUnlock`). Closing the sheet while the device works cancels the
  step. While the sheet's own call runs (Unlock, Try again, Refuse, Open it), it doesn't close, so
  a device step that call starts can't go on unseen; should the call never answer, it closes again
  after its budget and says the unlock may have been done.
- **An app's open** is shown in the sheet beside its wallet, in the manager's lines, verbatim.
  "Open it for that app" is the person's consent (`approve_access` without a password), armed
  only once the wallet is unlocked; "Refuse" rejects it. While it waits the sheet has no Close,
  only a device step's Cancel. An open that names no wallet lists the unlocked wallets' accounts
  of the family asked for, and the person picks one.
- **Rules.** "Rule…" offers:
  - the device only;
  - the device and a password;
  - the device, or a password alone;
  - for a wallet whose holders give no unlock key, a password alone;
  - for any wallet, always unlocked: no protection, open from the start, and no Lock. Moving it
    back to a protected rule gives it new keys.

  Each says what it gains and what it gives up. A keystore wallet's "device" is its own keystore
  password. A new way that takes the device asks the device again, and a new password is made
  before the rule that takes it. From Apply's click ("Use this rule", "Make new keys") until its
  last call answers, Apply and Close are off and Escape doesn't close the sheet. New keys are asked
  from the wallet's key generation the sheet shows, and the backend makes them only from it: a
  repeated call finds the wallet a generation on and changes nothing. Until a wallet read made
  after the first call says what the manager did, the backend remembers it asked (also when the
  call got no answer), so a repeat from the same generation changes nothing either; a call the
  manager refused can be tried again at once.
- **Passwords** are the Signer's own, on their own tab. They are named, can unlock several
  wallets, and are added, renamed, changed and removed here. Each is a card: its name with a pencil
  (rename), and on the right **Change password** and **Remove**, in a ⋯ menu where they don't fit;
  **Add password** sits above the list, or in the empty state. Every action happens in a sheet
  that waits for the backend's own answer: only a success clears and closes it, and a failure keeps
  what was typed and shows the error in the sheet. Cancel and Escape don't close it while it waits,
  as what it asked for may be done; an answer that never comes lets go of it after its budget, and
  the sheet then says the change may have been done. A press beside it doesn't close it. The sheet's fields
  are cleared whenever it hides, and leaving the tab closes it, so nothing typed stays in a hidden
  field. Remove always opens the sheet: a password a rule still takes isn't removed, and the sheet
  says which rules to change first.
- **New keys** wrap every way in again, so they need each way's factors. For a wallet a QR wallet
  holds, an option also moves to the device's next unlock key, for when the QR answer may have been
  photographed. It isn't offered otherwise: a card's, a Shell's or the keystore's answer never
  leaves this computer, and whoever could read it here could read the next one too.
- **Lock** locks one wallet, **Lock all** every wallet. Lock all is armed only while a wallet a
  lock would close is unlocked: an always-unlocked wallet stays open whatever is locked, so it
  doesn't count.
- **`wallets.unlock`** (`{ seeds?, signer?, openHandle? }`) opens the sheet for the wallet an open names,
  else for each locked one of `seeds`, or each locked wallet when it names none, one after another
  in the wallets' order. It is answered `ok` once the last unlocks (or, with an open, once the open
  settles approved), `ok` too when the person closes the sheet after unlocking at least one, and
  `cancelled` when they close it having unlocked none; a second ask that brings up a wallet
  displaces the first, and one answered at once displaces nothing. **Skip**
  leaves the wallet on screen locked and goes on to the next, for one whose device is not at hand.
  `seeds` are the signer manager's ids, or, with `signer`, that signer's own names for its seeds, as
  its holder entries carry them (the keystore's app asks for the keystore's locked wallets so). Seeds
  that name no wallet are answered `bad_request`.

## Intents

The Signer provides `wallets.unlock` (above) and `evm.signing.approve` (`{ handle }`): the
manager's request is put on screen, and answered `ok` once it settles approved, `cancelled`
when it settles otherwise, when **Back** puts it off, when another request takes the screen, or
when it arrives while a device signs the request on screen (the person approved that one, so
nothing takes its place until it settles; the asked-for request comes up after), `failed` when
Back or another request ends one whose approve got no answer, and `bad_request` when the manager
holds no such request. Asked for again, the new ask waits beside the first, since nothing says
the first was withdrawn: the request on screen stays as it is, and its outcome answers each ask
(`intents_module` refuses the answer to one withdrawn or past its backstop).

Its backend, `evm_signer_ui_backend`, answers both through `intents_module`: `deliver()` takes
them and the backend responds as above, telling the view what to show (`unlockAskJson`, and
`approvalRequested`). Each answer goes again while `intents_module` doesn't reply to it, up to
three calls, as a second copy of one that arrived is refused; a refusal (it no longer waits for
that answer: answered, withdrawn by its asker, or past its backstop) is logged and not sent again.
The Signer isn't told when an asker withdraws (there is no cancellation protocol for providers
yet): what it asked for stays on screen, and deciding it still acts on the manager's request. When
`intents_module` restarts, the deliveries from before it are dropped wherever they are (waiting
on screen, held behind a decision, not taken yet, or waiting on the manager), as nobody is left to
hear them, and an answer to one isn't sent again; what is on screen stays. An `evm.signing.approve` naming a request the manager doesn't hold
awaiting a decision is answered `bad_request` before anything on screen changes: no app ends
another's request by naming it. A delivery that arrives while a decision's call waits for the
manager (approve, reject, a request claimed, an unlock step, an open's answer) is taken once that
call has returned, in the order deliveries came.

When the app closes (`aboutToUnload`), every delivery still waiting is answered with what is
known: `ok` for a request approved here or an ask whose wallet is unlocked; `cancelled` for one
rejected here, or an Unlock sheet with nothing under way; `failed` where it may still happen (a
request not decided, which the manager keeps and the Signer shows again when it is back, a device
still signing, a device step, its call still out or unanswered, or an app's open still waiting). A decision
whose call to the manager is out when it begins (an approve, an unlock step) is waited for, so its
app hears what it did; these answers go once the call returns, or at 7 s with what is known then.
A delivery that comes while the app closes, or one still being looked into when it began closing,
is answered the same way. The unload waits until every delivery taken has its answer's reply,
those sent before it began and their retries included, and every decision call has returned, for
at most 9 s: the host (Basecamp, logos_host) tears the backend down after 10 s. Each call made as
it closes gets the shorter of 2 s and the time left, and none is sent again past 9 s. Once it is
done (that last reply came, there was nothing to wait for, or the 9 s are up), a delivery is
refused: the host may take the app down before an answer to it could go out. From
then on nothing new is started: no queue or wallet read, and no claim or decision goes to the
manager. The view answers no intent itself: an app that
asks on Basecamp's QML intent path gets no answer from the Signer, and Basecamp ends its request
as `timeout`.

Passwords and PINs cross from this QML to this backend for the same reason the vault password does:
the two are one trust unit, and only the backend talks to the manager. The backend sends them in
one call and wipes its copies.

## Signing without a password is not offered

The Signer never unlocks an account for signing, and no longer sends the person to the keys app to
do it: "unlock" here means a wallet's data, in Wallets. The manager's unlock is still there for a
custodian to grant (the e2e's probe does); a request it covers shows no password field, and the
signer line says no password is needed.

## What the backend must never do

Persist the password, log it, place it in a PROP, or emit it in an event. It
holds the password only for the duration of the `approve` call and wipes its
copy afterwards.

## Known gaps

- **Two name stores.** The Signer shows the manager's public and private names but no longer edits
  them (the backend's `setNames` stays, unused by the view). The Keycard app's rename writes its
  own store, so a rename there doesn't reach the Signer until the owning apps write the manager's
  names.
- **No autoload.** If this plugin is not open, `request_approval` still succeeds
  and the record waits — but nothing shows it. If the user also closes the
  requesting tab, the system stays correct and becomes silent. A shell attention
  channel is the fix and is not in this repo.
- **No OS-level modality.** The plugin root is a `QQuickItem`, so the sheet is
  modal within its own tab, not always-on-top.

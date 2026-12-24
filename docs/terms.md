# Military Proton — Terms of Use

> **Offline-first (owner decision, 2026-12-24):** Military Proton
> requires no account, login, server, or network. Signing, the
> contract, day records, and enforcement all live on the phone in
> encrypted local storage (Android Keystore AES-GCM / iOS Keychain).
> Nothing leaves the device. The Supabase backend in this repo is
> dormant optional/future code, not required and not contacted by
> the shipped build. Honest limit, accepted by the owner: clearing
> app storage or uninstalling removes enforcement and all local
> data — there is no server backstop or restore.

_Last updated: 2026-12-24. Support: use the contact channel shown on
the app's store listing._

## The product, plainly

Military Proton lets you sign a self-imposed 90-day discipline contract:
blocked apps, notification windows, daily/weekly gaming caps,
short-video blocking, prayer/routine anchors and deep-work blocks. By
signing you accept the core rule, shown on the agreement screen before
you confirm: **rules can only be tightened, never weakened or
time-shifted, for 90 days.** There is no pause, skip, streak repair, or
rule-removal function, in the app or through support.

## Your responsibilities

- You are an adult using the app on your own device and account.
- The rules you sign are yours. Choose limits you can live with;
  support cannot loosen a signed contract for you.
- Emergency functionality is kept available above every block rule:
  emergency calls, the phone dialer, system alarms, ongoing and
  call/alarm-category notifications, notifications from your default
  SMS app (including SMS one-time passcodes), and your named
  emergency contacts through the dialer. One honest limit: a bank
  app's own push notification, including a bank-app push OTP, is not
  whitelisted and can be suppressed during locked or
  notification-block windows. You remain responsible for your own
  safety, for checking how your bank delivers OTPs before signing,
  and for keeping other means of emergency communication available.
- Religious anchor times are calculated astronomically from your
  chosen method and the coordinates you confirm at setup; they may
  differ by minutes from your local mosque/temple/church timetable or
  moon-sighting. The app is a discipline tool, not a religious
  authority.

## What the app cannot do

The app cannot prevent uninstalling, revoking permissions, Safe Mode,
factory reset, using another device, or deleting your account. It
removes in-app escape routes and keeps the contract on the server; it
does not override your operating system. Blocking quality depends on
your device, OS version and the permissions you grant; no uptime or
enforcement guarantee is made.

## Account and data

You need an account for the server-backed contract. Keep your login
secure; activity under your account is yours. Data handling is
described in the Privacy Policy (`docs/privacy-policy.md`).

### Deleting your account

You can delete your account in the app — **Settings (the Locked
settings screen) → Delete account**, then type **DELETE** to confirm —
or on request through the contact channel on the app's store listing
if you can no longer access the app.

Deleting your account deletes the account and, with it, your contract
(active or completed), locked rules, daily records, anchor history,
tamper/bypass records, the contract event ledger, emergency contact
numbers, stored coordinates and device identifier, permanently.
Nothing is retained beyond what the law requires to be kept. Once the
server confirms the deletion, removal of your contract data from the
live database is immediate; the login credential record is removed
through the authentication provider's admin process, completed within
30 days, as are any residual copies in encrypted backups or server
logs.

Deletion during an active contract is an account exit, not a weakening
path: it ends the contract and all progress with the account, and
there is no way to delete or loosen the rules while keeping the
account. Deletion needs a connection and a failed or offline attempt
deletes nothing; after the server confirms, the app clears your local
session, and on-device enforcement ends when you uninstall the app
(deactivating Device Admin first if you enabled it). Uninstalling
remains possible at any time, but without deletion the server account
still exists.

## Acceptable use

Do not use the app to control another person's device without their
informed consent, attempt to extract other users' data, or abuse the
backend (rate limits and integrity checks apply; tamper events are
logged to your own record).

## Availability and changes

The service may change or be discontinued with reasonable notice;
active contracts will be honoured or exported where feasible. Terms
changes will be announced in-app; continuing to use the app after they
take effect accepts them. A signed contract's rules are never changed
by a terms update.

## Liability

To the maximum extent permitted by law, the provider of the app is not
liable for indirect or consequential loss arising from use of the app,
including notifications suppressed under rules you signed (see the
bank-app push OTP limit above), or consequences of limits you set for
yourself. Nothing here limits liability that cannot be limited by
law, or your statutory consumer rights.

## Governing terms

These terms are governed by the laws of your country of residence. If
any clause is unenforceable, the rest stands.

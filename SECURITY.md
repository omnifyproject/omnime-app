# Security policy

## What this app ships with

Omnime is a client. It talks to a backend API that does the real access control. Anything
compiled into the app is public by nature: an attacker can read it out of the APK. So this
repo contains no passwords, no private keys, no service account files, and no admin tokens.
Everything that looks like a credential in the source is a public identifier, listed below.

### Public identifiers (safe to be in the repo)

- Firebase Android API key and the other `firebase_options.dart` values. Firebase client API
  keys are meant to be embedded in apps. They identify the project, they do not grant admin
  access on their own.
- The Firebase project id, app id, sender id, and storage bucket.
- The Google OAuth web client id. It is an audience value checked on the server, not a secret.
- `OMNIFY_APP_ID` (the `X-App-Id` header). This is a client identifier issued by the backend,
  not a password. It is useless without a valid Firebase ID token.

### What is never in the repo

- Firebase service account JSON or any private key.
- The backend's `API_KEY_SECRET`, `STREAM_TOKEN_SECRET`, or `ADMIN_API_SECRET`.
- Signed keystores or `key.properties`. These stay on your machine and are gitignored.
- User data. Saved shows, watch history, and progress live in Firestore under the signed-in
  user's own document, locked down by `firestore.rules`.

If you fork this project for your own Firebase project, run `flutterfire configure` and it
will generate a new `firebase_options.dart` for you. Do not reuse someone else's project.

## Reporting a vulnerability

Open a private security advisory on the GitHub repo, or message the maintainer through
`@omnifylabs1_bot` on Telegram. Please do not open a public issue for anything that could let
someone read another user's data or bypass the backend's access control.

Include enough to reproduce: app version, Android version, the steps, and what you expected
versus what happened. A screen recording or a short log helps.

## Scope

In scope: this Flutter client, its local storage, the WebView embed handling, and anything in
`firestore.rules`.

Out of scope: the upstream content providers, and the backend API itself (its own repo owns
that). Reports about the API should go to the same Telegram contact.

## Supported versions

Only the latest published release gets fixes. If you build from `main`, track the changelog
and rebuild after security commits.

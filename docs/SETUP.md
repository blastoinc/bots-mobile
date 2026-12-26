# Set up Blasto Bots

If your team already runs Blasto Bots, ask for its HTTPS address and a workspace account. Skip to [Connect the app](#connect-the-app). **Try preview** uses sample data and cannot send email.

## How the pieces fit

```text
bots-mobile (Flutter)
    │ HTTPS /api
    ▼
Blasto Bots (bots.blasto.dev)
    ├── Blasto Core (core.blasto.dev)  workspace and identity integration
    ├── Blasto Vibe (vibe.blasto.dev)  optional projects and tasks
    └── Cloudflare Email Sending       transactional delivery
```

The app talks to one Blasto Bots Worker. The Worker handles the server integrations. Flutter uses a bearer token or session cookie and saves the signed-in session in secure storage. With shared sign-in it also contacts Blasto Core to sign in, renew tokens and sign out. Keep provider keys, database credentials and service tokens on the servers. Email and device push are separate settings.

## Deploy and pair the services

For administrators using the Blasto Inc services, confirm which hosts your organization manages before changing DNS. For a private installation substitute your own HTTPS hosts throughout.

1. Get the matching releases of [Blasto Core](https://github.com/blastoinc/core) and [Blasto Bots](https://github.com/blastoinc/bots). This Flutter repository contains the client. Use each service's deployment instructions for its database migrations, secrets and binding names.
2. Deploy Blasto Core first. In the Cloudflare dashboard open the deployed Worker, go to **Settings → Domains & Routes**, and add the custom domain `core.blasto.dev`. Confirm you can sign in and have access to the intended workspace.
3. Configure the Blasto Bots deployment with the Core origin `https://core.blasto.dev` and the workspace access credentials issued by your Core administrator. Use the deployment's secret store for credentials. Deploy the Bots Worker, attach `bots.blasto.dev` in the same way and check `https://bots.blasto.dev/api/state`. A sign-in challenge can be expected before authentication. An HTML landing page in place of API data after sign-in suggests a routing problem.
4. For optional project sync, deploy or use [Blasto Vibe](https://github.com/blastoinc/vibe) at `https://vibe.blasto.dev`. Configure the Bots integration for the same workspace and grant access to a project. Confirm that project appears in a signed-in conversation on the web.
5. Install the Flutter app from your team's distribution channel. For a development device with the Flutter SDK and platform tools installed, run `flutter pub get` and then `flutter run` from this repository.

## Connect the app

1. Enter your **Blasto URL**, such as `blasto.yourdomain.com`, and choose **Sign in with Blasto Core**. The app adds `https://` when you omit it, strips trailing slashes, and remembers the saved URL. It finds Blasto Bots and Blasto Core from that address. You can also choose **Scan QR code** and scan or paste a `blasto://qr-login?v=1` link from your self-hosted Blasto. Guided setup and preview stay under **More options**.
2. Finish sign-in in the browser. If this Blasto uses a password, open **More options**, choose **Sign in with a password**, and complete any authenticator challenge. Password managers can fill and save those fields for the entered URL. Confirm that the workspace shows the expected conversations. After a successful sign-in the app posts `{"client":"bots-mobile"}` once to `/api/setup/walkthrough/progress`. That acknowledgment lets Core mark **Mobile app pairing** complete. A missing route or network error does not block sign-in. After you are signed in, open the account menu and choose **Scan QR to sign in another device** to approve a second phone or computer.
3. Open **Settings → Guided setup** and choose **Refresh** after changes. Complete steps are ready, pending steps need attention, and optional steps can be skipped. **Dismiss walkthrough** saves the collapsed state. Return here and choose **Reopen walkthrough** to restore it.
4. Choose **Verify email**, request a message for your account address, then enter the verification token and select **Confirm email**. Before sign-in, find it under **More options** after you open password sign-in.
5. Open **Email notification preferences**, change the categories offered by the server and select **Save preferences**. Security alerts and password resets stay enabled. Refresh to check the saved values.
6. Optionally link a Blasto Vibe project to a conversation in Blasto Bots on the web.
7. Open **Settings** and choose **System**, **Light** or **Dark**. System follows the device. The app stores `theme_preference` locally and syncs it through `GET` and `PUT /api/profile/theme` when that route is available.

## Shared Blasto Core sign-in

One Blasto Core sign-in works across the Blasto apps. Enter your Blasto URL and choose **Sign in with Blasto Core**. The app offers Core sign-in when the Bots server reports `sso_enabled: true` with `sso_login_url: "/api/auth/sso/login"` at `/api/auth/status` or `/api/auth/session`. Other servers keep password sign-in under **More options**.

In Blasto Core, register this public client before you use it. Without it, Core shows an error page in the browser.

```json
{
  "client_id": "bots-mobile",
  "app": "bots",
  "name": "Blasto Bots mobile",
  "public": true,
  "redirect_uris": ["blasto-bots://auth/callback"]
}
```

**Settings → Sign out of all Blasto apps** ends the Core session everywhere. If you sign out in another app, this app returns to sign-in after its next request to the server. **Switch server** removes the session from this device only.

## Configure and check Cloudflare Email Sending

Follow [Cloudflare's sending guide](https://developers.cloudflare.com/email-service/get-started/send-emails/) to onboard a sender domain such as `blasto.dev`, verify its DNS records and authorize a test recipient where required. Configure the sending Worker with the email binding or server API credentials supported by your deployment and a From address on that domain. Redeploy after changing bindings.

The server decides when to send a welcome message on account creation, issues verification and password-reset tokens, and applies saved categories to notification events. Cloudflare handles delivery. Check the inbox and delivery logs after a test send from the live guide. A successful request alone does not confirm delivery.

To recover an account, enter the same Blasto URL, open **More options → Sign in with a password**, choose **Forgot password**, and enter the account email. Use the latest token from the message and choose a new password. If you closed the panel, open **More options → Reset password** directly. Sign in again. Keep tokens private.

## Troubleshooting

- **Cannot connect**. Check HTTPS, DNS and the Worker route. Enter your Blasto URL without a path. Use **Switch server** to correct it.
- **Wrong workspace or missing projects**. Check Core pairing, workspace permissions and the Vibe project grant on the server.
- **Unavailable feature**. Older Workers may lack individual routes. The guide still shows a local checklist. Upgrade the relevant Worker and refresh. A permission message may require signing in or asking an administrator.
- **Missing email**. Check the recipient, spam folder, sender verification, sending limits and server delivery logs. Allow time for DNS changes. Request a fresh token if an earlier one expired.
- **Settings did not save**. Refresh to reload server values, check your session and retry.

## API expectations for server maintainers

All paths below are relative to `/api/`. These are the client's expected JSON fields. Check them against your deployed release.

| Route | Request or response |
| --- | --- |
| GET setup/walkthrough | `steps` array with `id`, `title`, `description`, `status` (complete, pending or optional), plus top-level `dismissed` |
| POST setup/walkthrough/progress | `dismissed` boolean, or `client` set to `bots-mobile` after a successful sign-in |
| POST auth/forgot-password and auth/verify-email/request | `email` |
| POST auth/reset-password | `token`, `newPassword` |
| POST auth/verify-email/confirm | `token` |
| GET and PUT notifications/email/preferences | Boolean category map including `security` and `passwordReset`. GET also accepts a `preferences` wrapper. |
| GET and PUT profile/theme | `theme_preference` is `system`, `light` or `dark`. Responses include `synced`. Missing routes keep the device choice. |
| GET email/status | `configured`, `enabled`, `from` |
| POST email/test | `to` recipient address |

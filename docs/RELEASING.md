# Releasing LanLink

LanLink is distributed for free, outside the Mac App Store, with a
**self-signed** code-signing certificate and **Sparkle** updates
(design: `docs/designs/lanlink-v2.md`, Technical Plan §12). There is no
paid Apple Developer ID, so friends approve the first launch once with
"Open Anyway".

## One-time setup

### 1. Create the self-signed certificate

1. Open **Keychain Access → Certificate Assistant → Create a Certificate…**
2. Name: `LanLink Self-Signed` (exactly; `project.yml` and
   `scripts/ExportOptions.plist` use this name).
3. Identity type: **Self-Signed Root**. Certificate type: **Code Signing**.
4. Tick **Let me override defaults**, set the validity to **7300 days**
   (20 years) and accept the remaining defaults.
5. In the **login** keychain, select the certificate *and* its private
   key, then **File → Export Items…** as `LanLink.p12` with a strong
   password.

Keep the `.p12` and its password in a password manager. If they are
lost, the next build has a different signature: every friend must
reinstall by hand (Sparkle refuses an update signed differently).

### 2. Create the Sparkle signing keys

```bash
curl -fsSL -o sparkle.tar.xz https://github.com/sparkle-project/Sparkle/releases/download/2.6.4/Sparkle-2.6.4.tar.xz
```

```bash
mkdir sparkle && tar -xf sparkle.tar.xz -C sparkle
```

```bash
./sparkle/bin/generate_keys
```

It prints a public key. Put it in `LanLink/Resources/Info.plist` as the
value of `SUPublicEDKey` (it is empty until you do; the updater stays
off while it is empty). Export the private key for CI:

```bash
./sparkle/bin/generate_keys -x sparkle_private_key.txt
```

Back the private key up in a password manager, then delete the file.

### 3. GitHub secrets and the `release` environment

In the repository's **Settings → Environments**, create an environment
named `release` with yourself as **required reviewer**. Add these
environment secrets:

| Secret | Value |
| :--- | :--- |
| `SIGNING_CERT_P12` | `base64 -i LanLink.p12` output |
| `SIGNING_CERT_PASSWORD` | the `.p12` password |
| `SPARKLE_ED_PRIVATE_KEY` | contents of `sparkle_private_key.txt` |

### 4. Run the spike once (design item 28)

Before the first public release, on macOS 14, 15 and 26, build v2.0.0
(`CURRENT_PROJECT_VERSION=1001`) and v2.0.1 (`1002`) locally with the
Release configuration, install the first from a downloaded DMG, update to
the second through Sparkle, and record in the design's Open Questions:

* the update installs (Q2);
* "Your ID" (the peer ID) is unchanged after the update (Q1) — if not,
  add a file-based key store as described in design item 3;
* whether "Open Anyway" is needed again;
* whether `IOPlatformUUID` is readable in the sandbox (Q3).

Take the Gatekeeper screenshots for the README (`docs/images/open-anyway-*.png`).

## Each release

1. Bump `MARKETING_VERSION` under `settings.base` in `project.yml`
   (for example `2.0.1`) and merge it to `main`.
2. Tag and push:

   ```bash
   git tag v2.0.1
   ```

   ```bash
   git push origin v2.0.1
   ```

3. Approve the `release` job when GitHub asks. It checks the tag matches
   `MARKETING_VERSION`, archives with build number
   `1000 + run number`, signs with the self-signed certificate, builds the
   DMG, generates `appcast.xml` with the Sparkle key, and publishes both to
   a GitHub release. Installed copies find it through
   `releases/latest/download/appcast.xml`.

## If a key leaks

* **Signing certificate:** create a new one, update the secrets, and ask
  every friend to download and install the new DMG by hand.
* **Sparkle private key:** run `generate_keys` again, ship a release with
  the new `SUPublicEDKey`, signed with the *old* key so installed copies
  accept it, then switch the secret.

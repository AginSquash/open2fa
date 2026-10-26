# Security

Open2FA is a local TOTP vault for iOS 17+ and Mac Catalyst. Secrets stay on the device. The only network access is the user's private CloudKit database. There is no analytics.

## Threats this design addresses

- A stolen `.o2fa` backup
- A copy of the local database
- A RAM dump after the app has been backgrounded
- The app-switcher snapshot and screen recording
- Offline guessing of the password from the salt and the wrapped key
- Swapping or reordering records in iCloud

It does not protect an unlocked session on a jailbroken device (the data key is in memory until the lock timeout), and it does not hide ciphertext from the owner of the Apple ID.

## Keys

Each account is sealed with a random 256-bit **data key** (DEK): AES-256-GCM, a fresh 12-byte nonce, and **additional authenticated data equal to the record id**. Ciphertext cannot be moved onto another id.

The password never encrypts the accounts. It is stretched with PBKDF2-HMAC-SHA256 (600,000 iterations, 16-byte salt from `SecRandomCopyBytes`) into a **key-encryption key** (KEK). The KEK only wraps the DEK. Changing the password rewrites that wrap and does not re-encrypt or re-upload the accounts.

A header (`iterations`, `salt`, `wrappedDEK`, optional `legacyWrapped`, `dekCheck`, `revision`, `minReaderVersion`) is stored locally and as one CloudKit record with a fixed name. A header is accepted only when the entered password opens it and it wraps the same DEK, or when a newer revision wraps the DEK already in memory (`dekCheck`). Any other iteration count is rejected.

Before migration off the old format, the previous key material (salt, IV, verifier) may still sit in the Keychain service `com.vladvrublevsky.open2fa.local`. It is not synchronized through iCloud Keychain. The DEK itself is stored only under `com.vladvrublevsky.open2fa.biometric` with `.biometryCurrentSet`, and only if biometric unlock is on. Reading it requires an already-evaluated `LAContext`. A failed `dekCheck` deletes that key. Changing the enrolled face or fingerprints invalidates it. The fallback is the password, not the device passcode.

## `.o2fa` version 8

A backup does not reuse the vault key. It has its own salt and its own PBKDF2 key (same 600,000 iterations).

| Field | Meaning |
|---|---|
| `core_version` | `8.0.0` |
| `exportKDF.iterations` | `600000` |
| `exportKDF.salt` | base64, 16 bytes |
| `iv` | 12-byte AES-GCM nonce |
| `accounts` | ciphertext \|\| 16-byte tag |
| `accountsCipherVersion` | `2` |

The AES-GCM additional data is the UTF-8 bytes of `open2fa.backup.v8`. There is no plaintext export.

Older files are still imported, then re-encrypted with the current scheme:

- **7.0.0** carries `publicEncryptData` (salt, verifier) and a CryptoSwift AES-GCM blob under the key those parameters describe.
- **Legacy** files are AES-CBC with an MD5 password. They are import-only.

## iCloud

Account records use the private zone `AccountObjectsZone`, record type `AccountObject`, fields `iv`, `account_data`, `isDeleted`, `cipherVersion`. The vault header is a separate record. Turning sync off on one device stops that device only. Deleting iCloud data is a separate action and removes the records for every device on the account. Two vaults are merged only when the remote header wraps this device's DEK.

## Reporting

Please report vulnerabilities privately to vladislav.vrublevsky@gmail.com. Do not open a public issue for an unfixed security bug.

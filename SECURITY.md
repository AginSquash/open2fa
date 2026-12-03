# Security

Open2FA is a local TOTP vault for iOS 17+ and Mac Catalyst. Secrets stay on the device. The only network access is the user's private CloudKit database. There is no analytics.

## Threats this design addresses

- A stolen `.o2fa` backup
- A copy of the local database
- The app-switcher snapshot and screen recording
- Offline guessing of the password from the salt and the wrapped key
- Moving an encrypted account payload to a different account ID

It does not protect an unlocked session on a jailbroken device (the data key is in memory until the lock timeout), and it does not hide ciphertext from the owner of the Apple ID.

## Session memory

On iPhone, losing activity immediately clears the displayed codes, the repository's decrypted list and screen state for secret disclosure. On Mac Catalyst, entering the background clears them. The repository retains the session key during the configured lock timeout so the user can return. Expiry releases the retained key when the process can run. When the OS resumes a suspended process, the lock controller checks elapsed monotonic time before granting access. Manual lock releases the session immediately.

Suspension, lock and an accepted header change revoke outstanding authorizations. Password checks for backup export and secret display use the current on-disk header. A decryption already running may retain its own copies until the task exits. Generation checks discard its result after revocation. Swift value types, copy-on-write storage, system cryptography and OS snapshots can retain additional copies. Clearing the app's references and overwriting a mutable buffer cannot guarantee erasure of every byte from RAM.

## Keys

Each account is sealed with a random 256-bit **data key** (DEK): AES-256-GCM, a fresh 12-byte nonce, and **additional authenticated data equal to the record id**. Ciphertext cannot be moved onto another id.

The password never encrypts the accounts. It is stretched with PBKDF2-HMAC-SHA256 (600,000 iterations, 16-byte salt from `SecRandomCopyBytes`) into a **key-encryption key** (KEK). The KEK only wraps the DEK. Changing the password rewrites that wrap and does not re-encrypt or re-upload the accounts.

The vault header lives locally and in one fixed-name CloudKit record. New headers carry an HMAC-SHA256 over all fields, keyed with HKDF-SHA256 from the DEK. A newer cloud revision can be adopted in the background when its tag verifies. A password change from an older v2 client requires the new password to unwrap the same DEK and the legacy recovery information to match. Password unlock adds a missing tag at the existing revision. An invalid tag requires recovery.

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

V2 authenticates each ciphertext and its account ID. The server modification date and deletion flag remain unauthenticated. A previously valid ciphertext can be replayed, and a new device has no trusted history with which to detect every rollback. An unlocked client preserves the highest counter it has seen for the same HOTP secret. Two offline devices can still issue the same HOTP code.

The local outbox remembers the revision of each edit through delivery. Incoming conflicts and malformed records are retained on disk for inspection. Current clients include a shared CloudKit record in each atomic account upload. Changing that record during an explicit replacement prevents an older in-flight batch from committing. Released clients that predate this mechanism can still write directly to the shared zone. Disconnect those clients before replacing or clearing the cloud vault.

Account records use the private zone `AccountObjectsZone`, record type `AccountObject`, fields `iv`, `account_data`, `isDeleted`, `cipherVersion`. The vault header is a separate record. Turning sync off on one device stops that device only. Deleting iCloud data is a separate action and removes the records for every device on the account. Two vaults are merged only when the remote header wraps this device's DEK.

After v1 migration, cleanup confirms the authenticated header in iCloud and removes only recovery records that open with the v1 key wrapped by that header. Failed or incomplete cleanup is retried on a later unlock.

## Reporting

Please report vulnerabilities privately to vladislav.vrublevsky@gmail.com. Do not open a public issue for an unfixed security bug.

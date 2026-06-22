# Credential Handling (CRITICAL)

Secure handling of the OpenRouter API key and the encryption passphrase. These rules are non-negotiable; never relax them.

* **Secure API Key (CRITICAL):** The OpenRouter API key MUST NEVER be hardcoded and MUST NEVER be placed in `src/shared` (which replicates to clients). It is stored **encrypted at rest** in the global DataStore (`DataStoreService:GetDataStore("AgentSystem"):GetAsync("OpenRouterAPIKey")`), fetched once at boot, **decrypted server-side** (`Crypto`/`ApiKeyStore`), and cached in memory.
* **Encryption Passphrase is NOT hardcoded:** The decryption passphrase is provisioned at runtime — an authorized player (place owner or an `ADMIN_USER_IDS` entry) enters it through a GUI modal when it is missing. It is persisted by `PassphraseStore` in the config DataStore and held server-side only; it never lives in source control or `src/shared`. The provisioning intent is re-validated on the server (never trust a client claim of being an admin).

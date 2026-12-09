# Website catalog migration

The public landing, Privacy, Terms and Support pages for this app were consolidated into `/Users/mac/Projects/1moby-app-catelog/sites/all-sensors` on 17 November 2026. Shared catalog, build/deployment instructions and the exact verification/deployment status are in `/Users/mac/Projects/1moby-app-catelog/README.md` and `docs/verification.md` there.

The catalog base is `https://apps.1moby.com/all-sensors/`, with `privacy/`, `terms/` and `support/` pages. The catalog uses only `https://apps.1moby.com`; the owner retired the AnyAgent alias on 17 November 2026. These are configured destinations; public reachability must be read back after deployment before changing App Store Connect or native app URLs.

Existing native source, keys, capabilities, installed app data, App Store Connect metadata and existing hosting were not modified by this website import. Original public URLs remain in place until their hosting/redirect migration is explicitly deployed. A Cloudflare Worker cannot redirect a different provider's `github.io` hostname by itself.

Edit website content in the consolidated project going forward. Source-specific privacy corrections and provenance are recorded in that site's README/source audit. Building or publishing the catalog does not establish native App Store release approval.

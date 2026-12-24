# Release pipeline

**Why:** releasing is by hand today: `wrangler deploy`, building the package, and filling in the
store's upload form. One approval, of the merge, should do all of it.

## Decided by the owner

- Fully automatic, including the Garmin store, with the Garmin password as a GitHub secret.
- Nobody but the owner merges to `main`. Anyone may open a pull request.
- The repository is public.
- Since 2026-12-24, approving the merge is enough: a release no longer asks for an approval of its own.

## Approaches to the store upload

| | Trade-off |
| --- | --- |
| **Automatic (picked)** | One approval does it all. Garmin has no public upload API, so it uses the dashboard's own calls, which can change. A two-step sign-in would block it. |
| By hand | No password on GitHub, but a few minutes of work for each release. |

Building on GitHub and uploading by hand gains nothing: the build also needs the Garmin login, to
download the watches' files.

## How it works

- `checks.yml`, on every pull request, with no secrets: the server's type check and end-to-end
  tests, the store script's tests, and that a new watch version has its "What's New" text.
- `release.yml`, on every push to `main`: works out what is not live yet. The server is compared with
  the `server-live` tag, and the watch app's version in `manifest.xml` with the `v<version>` tags. If
  something is new, it runs one job:
  1. Build and sign the public app's package, and keep it as an artifact.
  2. Sign in to the store and check that the upload would work. Nothing is live before this passes.
  3. Deploy the server, check that it answers, and move `server-live`.
  4. Upload the version to the store with its "What's New", then make the GitHub release `v<version>`.
- One job, and its secrets stay in the `release` environment: a workflow on another branch can't
  read them.
- The server goes first, since a new app may need it. Installed versions must keep working (CLAUDE.md).
- Every step can be repeated: a failed release is run again and skips what is already done.
- "Check only" (run by hand) does steps 1 and 2 and tests the Cloudflare token, and changes nothing.

## Not included

- The beta app, the cable installer, and the listing's title and form fields: by hand. (The description and
  images were by hand too at first; they are released with the rest since 1.2.0.)
- Building the watch app on pull requests: it needs the Garmin login, which pull requests must not get.
- Undoing a bad deploy: by hand, with `npx wrangler rollback`.

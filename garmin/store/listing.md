# Connect IQ store listing (public app)

New versions are uploaded by the Release workflow (see [releasing.md](../../docs/releasing.md)), with the
text in [whats-new/](whats-new/README.md), and so are the description and the images (see
[Texts and images](#texts-and-images)). The rest of the listing is by hand, as below.

What to enter at <https://apps.garmin.com/developer/upload>. The package comes from
`tools/build-store.ps1 -Public`. Do **not** tick "Beta App". The images show made-up data only:
never upload a screenshot of a real schedule.

## Before submitting

- [ ] Whoever runs kakas.org agreed, in writing, to a public app that uses the site's name and data.
      (Garmin's guidelines ask for permission to use someone else's name.)
- [ ] The server is deployed with the privacy page, so
      <https://kakas-mcp.doronm.workers.dev/privacy> is live.
- [ ] The current version was tried on a real watch, including an alert before an event.

## Fields

| Field | Value |
| --- | --- |
| Category | Tools |
| Collects user data | Yes. Privacy policy: `https://kakas-mcp.doronm.workers.dev/privacy` |
| ANT+ profiles | No |
| Regional limits | Yes: Israel only |
| Images | See [Texts and images](#texts-and-images) |
| Email address | `CONTACT_EMAIL` in `server/wrangler.jsonc`. It is shown publicly |
| Source code URL | Empty |
| App migration (new watches added by Garmin) | No: each watch needs its layout checked first |
| Earns money | No |

## Texts and images

The Release workflow keeps these the same as the files here, so change them here and never on the
dashboard: a change made there is overwritten by the next release that touches the listing.

| On the store | File |
| --- | --- |
| Description, in Hebrew and English | `description.md` |
| What's New of the current version | `whats-new/<version>.md` |
| Cover image (the app's icon on the store) | `cover-500.png` |
| Device icon, only if the store already has one | `icon-128.png`, and `icon-128-64.png` in 64 colours |
| Hero image, in both languages | `hero-1440x720.png` |
| Screen images, one to five, in the order of their names | `screen-*.png` |

`tools/make_store_images.py` makes all the images from `preview-screens.png` and `tools/logo.png`.
The titles are set by hand: קקסיה in Hebrew, Kakas in English.

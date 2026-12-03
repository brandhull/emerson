# Versioning

Emerson uses [Semantic Versioning](https://semver.org): `MAJOR.MINOR.PATCH`.
One version covers the Mac app and the iPhone and iPad app. While it is below 1.0,
the minor number carries new features and the patch number carries fixes.

| Bump | When |
|---|---|
| **PATCH** `0.3.x` | Bug fixes, wording and layout tweaks, small polish. No new capability. |
| **MINOR** `0.x.0` | A new feature or a visible change in behavior. |
| **MAJOR** `x.0.0` | A redesign, or a change to the files or settings that needs migrating. 1.0 is when I rely on it fully. |

Several fixes can ship in one patch; don't bump per commit. When a release mixes
a fix and a feature, the bigger one wins.

## The build number

Separate from the version: the git commit count at build time
(`git rev-list --count HEAD`). `build.sh` stamps it into the Mac app's
`CFBundleVersion`, and a post-build script does the same for the iPhone and iPad
app. Settings shows both, like `0.3.0 (97)`, so you can tell which build is
installed on a device.

## Cutting a release

1. Move the `[Unreleased]` entries in `CHANGELOG.md` under a new
   `## [x.y.z] - YYYY-MM-DD` heading.
2. Set the same version in `build.sh` (`VERSION=`) and `iOS/project.yml`
   (`MARKETING_VERSION`).
3. Commit: `Release x.y.z`.
4. Tag it: `git tag -a vx.y.z -m "Emerson x.y.z"`.
5. Build and install on each device.

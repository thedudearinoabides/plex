# Security policy

## Reporting a vulnerability

Please report security problems in this repository's build pipeline,
scripts or image configuration privately through GitHub's
[private vulnerability reporting](https://github.com/thedudearinoabides/plex/security/advisories/new).
Do not open a public issue.

Vulnerabilities in Plex Media Server itself (Plex's software inside the
image, including the libraries Plex bundles with it) must be reported to
Plex through their [security page](https://www.plex.tv/about/privacy-legal/security/);
this project cannot fix them.

## Where the Plex software comes from

The image contains Plex's official Debian package for each architecture,
downloaded from `downloads.plex.tv` as listed by Plex's public download API
(`plex.tv/api/downloads/5.json`). **Plex only publishes a SHA-1 checksum for
its packages.** SHA-1 is no longer collision resistant, so the pipeline does
two things:

1. every download is checked against Plex's published SHA-1, and the
   version and URL are validated strictly before anything is downloaded;
2. the SHA-256 of the verified package is computed in CI, recorded in the
   image labels (`tv.plex.deb.sha1`, `tv.plex.deb.sha256`) and pinned by the
   build with `ADD --checksum=sha256:...`, so the build cannot use a file
   other than the one that was verified.

The package is unpacked, never installed: no maintainer scripts run.

## What is scanned

- **Image:** every build, and a daily rescan of the published image, with
  Trivy. Fixable MEDIUM or higher findings in Wolfi packages or this
  repository's layer block a release. Findings in Plex's own files
  (`/usr/lib/plexmediaserver`) are reported but do not block, since only a
  new Plex release can fix them. All findings are published (run summary,
  Security tab, signed `vuln` attestation on every image).
- **Code:** every push and pull request: ShellCheck (shell scripts),
  Hadolint (Dockerfile), zizmor and CodeQL (GitHub Actions workflows), and
  Trivy (secrets, misconfiguration). Results are in the Security tab.
- **Practices:** OpenSSF Scorecard, published at scorecard.dev.

## Release integrity

Images are only built and pushed from `main`, by this repository's workflow,
in a protected environment. Every image is signed with Sigstore (keyless) and
carries an SBOM and a vulnerability attestation; see the README for
`cosign verify` commands.

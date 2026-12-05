# CI workflow (staged)

GitHub rejected the first push of the workflow because the personal access token
used for the push did not have **Workflows: Read and write** permission.

This is the ready-to-run workflow. Activate it by moving it to:

```text
.github/workflows/build-unsigned-ipa.yml
```

Then push with a token that has both:

- **Contents: Read and write**
- **Workflows: Read and write**

for `dwnw/ai-edge-webfetch-ios`.

The workflow runs on `macos-15`, installs XcodeGen, builds the app with code
signing disabled, packages `Payload/WebFetchDemo.app` into
`WebFetchDemo-unsigned.ipa`, and uploads it as an Actions artifact.

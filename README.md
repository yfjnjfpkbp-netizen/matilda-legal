# Matilda Legal for Mac

A private development preview for an Apple silicon Mac (M-series) running macOS 13.5 or later. Local review can read a text-based PDF or Word document, answer questions about its contents and keep the chat on your Mac.

## Open the app

1. Install **Node.js 24** using the macOS installer. [Official Node.js 24 downloads](https://nodejs.org/download/release/latest-v24.x/)
2. Download and extract the complete **Matilda-Legal-macOS-arm64.zip**, or clone this repository.
3. Open Terminal in the extracted folder or the cloned repository and run the following command.

```bash
bash scripts/run-dev.sh
```

To check the installation without opening a window, run `bash scripts/run-dev.sh --check`. Your projects, documents and chats are stored under `~/Library/Application Support/Matilda Legal Preview`, separately from the downloaded files.

## Optional hosted features

Local document review works immediately. Hosted Matilda chat and Jev require your own authorised Matilda Agent SDK and Client SDK, both version 1.0.0, and your own Matilda sign-in. If you have the two authorised npm archives, run the following from the extracted folder, replacing the example paths with yours.

```bash
npm install --no-save --ignore-scripts --package-lock=false \
  /path/to/matilda-agent-sdk-1.0.0.tgz \
  /path/to/matilda-client-sdk-1.0.0.tgz \
  zod@3.25.76 zod-to-json-schema@3.25.2
```

Reopen the app, then open **Settings → Connections** to sign in. Live hosted access still needs verification with a real account.

## Native build

This preview has a local ad-hoc signature. A downloaded copy may be blocked by macOS because it has no Developer ID notarization. With full Xcode installed, you can build the native app from the included Swift source and launch that copy.

```bash
bash native-source/build.sh
MATILDA_LEGAL_APP="$PWD/native-source/.build/MatildaLegal.app" bash scripts/run-dev.sh
```

Service source and rebuild instructions are in [services/legal](services/legal/README.md). The [third-party notices](services/legal/dist/THIRD-PARTY-NOTICES.txt) accompany the bundled document readers.

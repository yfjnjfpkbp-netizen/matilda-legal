# Matilda Legal service

This directory contains the TypeScript source for local document review, workspace storage and optional Matilda integrations. The release runs with Node.js 24. Rebuilding the service also uses npm.

```sh
npm install
npm run build
```

The build emits `dist/legal-service.cjs`, `dist/pdf.worker.mjs`, `dist/THIRD-PARTY-NOTICES.txt` and `dist/service-manifest.json`. Keep the service and worker side by side. Include the matching third-party notices in any updated package. The manifest lists the inputs, external modules and file hashes.

Local review, including text, PDF and DOCX import, works with the bundled document readers. The service loads the Matilda Agent and Client SDKs at version 1.0.0 when a hosted feature is used. A recipient who has authorised access can install those packages where Node resolves them from the running service bundle (for example, the extracted app folder's `node_modules`). Keep SDK archives, credentials and workspace data outside version control.

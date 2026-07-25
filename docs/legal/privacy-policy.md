<!--
  TEMPLATE - NOT READY TO SHIP AS-IS.

  This project has no shared backend: whoever deploys it is the data controller for
  their own users. Replace every {{PLACEHOLDER}} below with your own details before
  distributing a build.

      {{OPERATOR_NAME}}          your name or your company's legal name
      {{OPERATOR_EMAIL}}         a contact address you actually monitor
      {{OPERATOR_JURISDICTION}}  the governing law you operate under

  This is a starting point written by a developer, not legal advice. If you are
  shipping to the public, or to users in the EU/UK/California, have a lawyer read it.

  The same files are embedded in the app at ios-scanner/Resources/Legal/ - update
  both copies, they are read at runtime.

  See docs/selfhost/06-operating.md.
-->

# Privacy Policy for ScanToSketchUp

**Effective Date:** July 15, 2026
**Last Updated:** July 15, 2026

{{OPERATOR_NAME}} ("we," "our," or "us") built ScanToSketchUp as a free app. This
Privacy Policy explains how we collect, use, and protect your information when you use
ScanToSketchUp.

By using ScanToSketchUp, you agree to the practices described in this Privacy Policy. If you do
not agree, please do not use the app.

---

## 1. Information We Collect

### Information You Provide Directly

- **Account information.** If you create an account, we collect your **email address** (and, if
  you sign in with Google, the basic profile information Google shares — name and email). We use
  this to authenticate you and associate your scans with your account.
- **Your scans (user content).** When you choose to upload a scan, we store the `.scanpkg` you
  created — this is **geometric data** of the space (walls, openings, measurements) plus an
  optional low-resolution preview image. It does **not** contain photos or video of people.
- **Support requests.** If you email us, we receive your email address and the content of your
  message.

### Information Collected Through Device Sensors (on-device)

- **Camera and LiDAR.** ScanToSketchUp uses the camera and LiDAR sensor to scan a wall, corner or
  room. This sensor data is processed **on your device** to build the 3D geometry. We do **not**
  upload the raw camera feed or raw LiDAR point cloud to our servers — only the geometry you
  choose to upload.

### Information Collected Automatically

- **Basic technical data.** When the app communicates with our backend, standard request metadata
  (such as app version and timestamps) may be processed by our hosting provider to operate and
  secure the service.

### Information We Do NOT Collect

- We do **not** show ads or use advertising identifiers (IDFA).
- We do **not** use third-party analytics or tracking SDKs.
- We do **not** track you across other apps or websites.
- We do **not** sell your data.
- Scans stay on your device unless you explicitly upload them.

---

## 2. How We Use Your Information

We use the information we collect to:

- Authenticate you and provide ScanToSketchUp's core functionality (creating, storing and
  syncing scans);
- Store and serve the scans you upload so you can open them in SketchUp on another device;
- Respond to your support requests;
- Maintain the security and reliability of the service.

We do **not** use your information to sell data, build advertising profiles, or make automated
decisions that significantly affect you.

---

## 3. How We Share Your Information

We do not sell, rent, or trade your personal information. We share information only in these
limited circumstances:

- **Service providers (data processors).** We use the providers in Section 4 to operate the app.
  They only access data necessary to provide their service.
- **Legal requirements.** We may disclose information if required by law or valid legal process.
- **Safety.** We may disclose information to protect the rights, property, or safety of our users
  or the public.
- **Business transfers.** If the app or its assets are transferred, your information may be part
  of that transaction; we will notify you.

---

## 4. Third-Party Services

ScanToSketchUp uses the following third-party services as data processors:

| Service | Purpose | Privacy Policy |
|---------|---------|----------------|
| Supabase (hosting, auth & storage) | Account authentication and cloud storage of your uploaded scans | [Supabase Privacy](https://supabase.com/privacy) |
| Google Sign-In (optional) | Lets you sign in with your Google account | [Google Privacy Policy](https://policies.google.com/privacy) |
| Apple App Store | App distribution | [Apple Privacy Policy](https://www.apple.com/legal/privacy/) |

We do not use any advertising or analytics SDKs.

---

## 5. Data Retention

- **Account data (email).** Retained while your account is active. Deleted within 30 days of an
  account-deletion request.
- **Uploaded scans.** Retained while your account is active. You can delete any scan from within
  the app at any time; deleting your account deletes your scans.
- **On-device data.** Scans and projects kept only on your device remain until you delete them or
  uninstall the app.

---

## 6. Data Security

We implement reasonable technical measures to protect your information, including:

- Encryption in transit (TLS/HTTPS) for all network communication;
- Access controls so that scans are only accessible to the account that owns them (enforced by
  row-level security on the backend);
- Storing your session tokens in the iOS Keychain on your device.

No method of transmission or storage is 100% secure, but we take commercially reasonable steps to
protect your data.

---

## 7. Your Rights

You can:

- **Access** a copy of the personal data we hold about you;
- **Correct** inaccurate data;
- **Delete** your data — you can delete individual scans in the app, and delete your entire
  account (which removes your email and scans) from **Settings → Account → Delete account**;
- **Export** your scans (each scan can be exported/shared as a `.scanpkg` file);
- **Withdraw consent** by deleting your account and discontinuing use.

To exercise any right, contact us at **{{OPERATOR_EMAIL}}**. We respond within 30 days.

### For European Union / EEA Residents (GDPR)

- **Data controller:** {{OPERATOR_NAME}}, {{OPERATOR_EMAIL}}
- **Lawful basis:** performance of a contract (providing the service you requested) and your
  consent (for creating an account and uploading scans).
- You may restrict or object to processing, request portability, and lodge a complaint with your
  local Data Protection Authority.
- Our hosting provider may process data outside the EEA under appropriate safeguards.

### For California Residents (CCPA)

- **Right to know / delete:** you may request the categories and specific pieces of personal
  information we hold and request deletion.
- **We do not sell or share** your personal information for cross-context behavioral advertising.
- **Non-discrimination:** we will not discriminate against you for exercising your rights.

---

## 8. Children's Privacy

ScanToSketchUp is not directed to children under 13, and we do not knowingly collect personal
information from children under 13. If you believe a child has provided us information, contact us
and we will delete it.

---

## 9. Changes to This Policy

We may update this Privacy Policy. We will revise the "Last Updated" date and, for material
changes, provide notice in the app. Continued use after changes constitutes acceptance.

---

## 10. Contact Us

Questions about this Privacy Policy or your data:

**{{OPERATOR_NAME}}**
Email: **{{OPERATOR_EMAIL}}**

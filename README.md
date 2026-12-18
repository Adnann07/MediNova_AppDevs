# MediNova — Banglalink AppLink-Powered Clinical Simulation & Bangla First-Aid Platform

**MediNova App Features** https://drive.google.com/drive/folders/1y6pV2kejuSYLMMp7IhmoEx5f4HHk3tCd?usp=sharing

**MediNova** is a full-stack Flutter + Node.js medical education and first-aid training platform built around **Banglalink AppLink** telecom APIs (`CaaS`, `Subscription`, and `SMS`) for flexible micro-billing and subscriber lifecycle management in Bangladesh.

It serves two primary user groups through a unified mobile client (`Flutter 3.44.2`) backed by a dedicated EC2 API gateway (`Node.js`):
- **Medical Students & Trainees**: AI-simulated patient interviews, multi-doctor literature discussions (PubMed, OpenAlex, arXiv), on-device PDF/OCR case generation, Coswara respiratory auscultation audio, GenECG 12-lead ECG interpretation, NIH Open-i wound assessment training, and HL7 FHIR laboratory reasoning.
- **General Public & First Responders**: A **100% on-device Bangla Voice-Based CPR Camera Coach** powered by MediaPipe Pose & Hand Landmarkers (`mediapipe_vision`), implementing the VISIOCPR monocular compression-cadence methodology and 2025 AHA/ERC adult CPR cadence guidelines (`100–120 CPM`) with natural Bengali audio cues.

---

## Table of Contents

1. [System Architecture](#system-architecture)
2. [Banglalink AppLink API Integration (Core Billing & Telecom Engine)](#banglalink-applink-api-integration)
   - [Integrated AppLink APIs Overview](#1-integrated-applink-apis-overview)
   - [Dual-Plan Monetization Sequence](#2-dual-plan-monetization-sequence)
   - [Detailed Endpoint Specifications & Live API Outcomes](#3-detailed-endpoint-specifications--live-api-outcomes)
   - [Telecom Security, Idempotency & Session Architecture](#4-telecom-security-idempotency--session-architecture)
3. [Data Model & Entity-Relationship Diagram (ERD)](#data-model--entity-relationship-diagram)
4. [Clinical Education & First-Aid Feature Suite](#clinical-education--first-aid-feature-suite)
   - [For General Public & First Responders (Bangla CPR Camera Coach)](#for-general-public--first-responders--bangla-cpr-camera-coach)
   - [For Medical Students (Clinical Training Modules)](#for-medical-students--clinical-training-modules)
5. [Backend REST API Reference](#backend-rest-api-reference)
6. [Technology Stack & Repository Structure](#technology-stack--repository-structure)
7. [Installation, Build & Deployment](#installation-build--deployment)
8. [Verification Status & Clinical Safety Disclaimers](#verification-status--clinical-safety-disclaimers)

---

## System Architecture

```mermaid
flowchart LR
    User["Medical Student / First Responder\nFlutter 3.44.2 Android Client"]

    subgraph OnDevice["On-Device Processing (Zero Upload for Camera/Audio)"]
        Cam["CameraX YUV420/BGRA Stream"]
        MP["MediaPipe Pose + Hand Landmarker\n(pose_landmarker_lite.task, hand_landmarker.task)"]
        VISIOCPR["CprSignalProcessor\nMedian-3 + EMA + Peak/Valley CPM"]
        BanglaAudio["Bangla TTS (bn-BD)\n+ 10 MP3 Fallbacks (assets/cpr_audio)"]
        OCR["PDF Text + Tesseract OCR\n(assets/tessdata/eng.traineddata)"]
        Cam --> MP --> VISIOCPR --> BanglaAudio
    end

    subgraph EC2["AWS EC2 Backend (18.212.97.50)"]
        Proxy["Reverse Proxy (/medinova-api/api/*)"]
        NodeAPI["Node.js Gateway (server.mjs :8787)"]
        SubMod["AppLink Telecom Module (subscription.mjs)"]
        Proxy --> NodeAPI --> SubMod
    end

    subgraph AppLink["Banglalink AppLink API (https://api.applink.com.bd)"]
        AL_Sub["Subscription API\n/subscription/send\n/subscription/getSubscriberChargingInfo\n/subscription/query-base"]
        AL_Caas["Charging as a Service (CaaS)\n/caas/direct/debit\n/caas/otp/verify"]
        AL_Sms["SMS API\n/sms/send"]
    end

    subgraph BioAPIs["AI & Public Biomedical Data Sources"]
        Groq["Groq LLM Engine"]
        Lit["PubMed E-utilities · OpenAlex · arXiv"]
        OpenI["NIH Open-i Search & Images"]
        HF["Hugging Face Dataset Viewer\n(Coswara Audio & GenECG 12-Lead)"]
        FHIR["HL7 FHIR DiagnosticReport"]
    end

    User <--> OnDevice
    User -- "HTTP REST + HttpOnly Session Cookie" --> Proxy
    User -- "Direct Public HTTP Read (Media/Dataset Viewer)" --> HF
    User -- "Direct Public HTTP Read (Wound Module)" --> OpenI
    SubMod <-- "JSON POST (applicationId + password)" --> AppLink
    AppLink -. "Inbound Webhooks\n(/subscription/notify & /caas/chargingNotification)" .-> Proxy
    NodeAPI <--> Groq
    NodeAPI <--> Lit
    NodeAPI <--> OpenI
    NodeAPI <--> FHIR
```

---

## Banglalink AppLink API Integration

Banglalink AppLink is the monetization, subscriber identity, and telecom messaging backbone of MediNova (`APP_019260`). All AppLink credentials (`APPLINK_APPLICATION_ID`, `APPLINK_API_KEY`) remain strictly inside `/opt/medinova/backend/.env` on the EC2 host and are never compiled into the Flutter binary.

### 1. Integrated AppLink APIs Overview

| AppLink API Product | Base Path / Endpoints Integrated | MediNova Business Role | Auth / Payload Identifiers |
| :--- | :--- | :--- | :--- |
| **1. Charging as a Service (CaaS API)** | `POST /caas/direct/debit`<br>`POST /caas/otp/verify`<br>Inbound `POST /caas/chargingNotification` | Two-step OTP-authorized direct operator billing for **Tk 50 / 1-month** one-time pass (and **Tk 5** charge tier) | `subscriberId: "tel:88019..."`, `paymentInstrumentName: "Mobile Account"`, `Currency: "BDT"`, `requestCorrelator` -> `referenceNo` |
| **2. Subscription API** | `POST /subscription/send`<br>`POST /subscription/getSubscriberChargingInfo`<br>`POST /subscription/query-base`<br>Inbound `POST /subscription/notify` | Recurring **Tk 5 / day** daily subscription opt-in (`action: "1"`), opt-out (`action: "0"`), subscriber lifecycle verification, and base-size telemetry | `subscriberId: "tel:88019..."`, `action: "1"` / `"0"`, `subscriptionStatus` (`INITIAL`, `REG_PENDING`, `TRIAL`, `REGISTERED`, `UNREGISTERED`, `TEMPORARY_BLOCKED`) |
| **3. SMS API** | `POST /sms/send` | Outbound SMS delivery engine (`version: "1.0"`, UTF/GSM encoding, delivery status flag) for registered subscribers; isolated from anonymous OTP delivery after live `E1325`/`E1365`/`E1951` diagnostics | `destinationAddresses: ["tel:88019..."]`, `deliveryStatusRequest: "0"`, `encoding: "0"` |

### 2. Dual-Plan Monetization Sequence

At launch (`SubscriptionAccessScreen` in [lib/main.dart](lib/main.dart)), users choose between **Tk 5 / day** (Subscription API) and **Tk 50 / 1 month** (CaaS API) directly alongside phone number input (`019XXXXXXXX` or `88019XXXXXXXX`, normalized to `tel:88019XXXXXXXX`):

```mermaid
sequenceDiagram
    autonumber
    actor U as Subscriber (Banglalink)
    participant App as MediNova Flutter App
    participant BE as EC2 Backend (server.mjs / subscription.mjs)
    participant AL as AppLink Platform (api.applink.com.bd)

    U->>App: Enter 88019XXXXXXXX & select Plan

    alt Plan A: Daily Subscription (Tk 5 / day)
        App->>BE: POST /api/subscription/otp/request { phone, plan: "daily" }
        BE->>AL: POST /subscription/getSubscriberChargingInfo { subscriberIds }
        AL-->>BE: subscriptionStatus (UNREGISTERED / REGISTERED)
        opt Already REGISTERED or TRIAL
            BE-->>App: 200 { authenticated: true, plan: "daily" } + Set-Cookie
        end
        BE->>AL: POST /subscription/send { subscriberId, action: "1" }
        alt Immediate Activation (S1000 + REGISTERED)
            AL-->>BE: { statusCode: "S1000", subscriptionStatus: "REGISTERED" }
            BE-->>App: 200 { authenticated: true, flow: "subscription_direct" } + Set-Cookie
        else Operator Double Opt-In Required (E1338)
            AL-->>BE: { statusCode: "E1338", subscriptionStatus: "PENDING CONFIRMATION" }
            BE-->>App: 200 { pendingConfirmation: true, challengeId }
            U->>AL: Confirms SMS/USSD prompt on handset
            AL-->>BE: POST /api/subscription/notify { subscriberId, status: "REGISTERED" }
            U->>App: Tap "Check subscription status"
            App->>BE: POST /api/subscription/status { challengeId, phone }
            BE->>AL: POST /subscription/getSubscriberChargingInfo
            AL-->>BE: { statusCode: "S1000", subscriptionStatus: "REGISTERED" }
            BE-->>App: 200 { authenticated: true, plan: "daily" } + Set-Cookie
        end

    else Plan B: 1-Month One-Time Pass (Tk 50 / 1 month via CaaS)
        App->>BE: POST /api/subscription/otp/request { phone, plan: "monthly" }
        BE->>AL: POST /caas/direct/debit { subscriberId, amount: "50.00", Currency: "BDT", externalTrxId }
        AL-->>BE: { statusCode: "P1003", requestCorrelator, internalTrxId }
        Note over U,AL: AppLink sends charging authorization OTP via SMS (no charge yet)
        BE-->>App: 200 { flow: "caas_otp", challengeId (HMAC signed) }
        U->>App: Enters SMS OTP
        App->>BE: POST /api/subscription/otp/verify { challengeId, otp }
        BE->>AL: POST /caas/otp/verify { referenceNo: requestCorrelator, otp, sourceAddress }
        AL-->>BE: { statusCode: "S1000", statusDetail: "Success" }
        AL-->>BE: Async POST /api/caas/chargingNotification { externalTrxId, paidAmount, balanceDue: "0", statusCode: "S1000" }
        BE-->>App: 200 { authenticated: true, plan: "monthly", subscriptionStatus: "REGISTERED" } + Set-Cookie

    else QA / Evaluator Universal Bypass
        U->>App: Enter "6767"
        App->>BE: POST /api/subscription/otp/request { phone: "6767" }
        BE-->>App: 200 { authenticated: true, bypass: true, phoneSuffix: "6767" } + Set-Cookie
    end
```

---

### 3. Detailed Endpoint Specifications & Live API Outcomes

All requests below were verified live from the EC2 backend against `https://api.applink.com.bd` using provisioned credentials (`APP_019260`) on whitelisted test subscriber `tel:8801912241600`. Because every AppLink response embeds application-level status codes (`S*` = Success, `P*` = Partial/OTP in flight, `E*` = Error / Double Opt-In Confirmation) inside HTTP `200`, `subscription.mjs` inspects `statusCode` and payload fields directly rather than relying solely on transport HTTP codes.

#### API 1 — Charging as a Service (CaaS API)

**1A. CaaS OTP Generation (`POST https://api.applink.com.bd/caas/direct/debit`)**
- Implemented in: `createAppLinkCaasDebitPayload` & `inspectAppLinkCaasDebitResponse` ([subscription.mjs](subscription.mjs)) and `POST /api/subscription/otp/request` ([server.mjs](server.mjs)).
- Verified Live Request (`tel:8801912241600`):
```json
{
  "applicationId": "APP_019260",
  "password": "<APPLINK_API_KEY>",
  "externalTrxId": "17975430715521600",
  "amount": "5.00",
  "paymentInstrumentName": "Mobile Account",
  "subscriberId": "tel:8801912241600",
  "Currency": "BDT"
}
```
> Note: AppLink's CaaS debit schema requires capitalized `"Currency": "BDT"`. `externalTrxId` is generated per logical charge (`generateExternalTrxId`), and `requestCorrelator` is stored inside an HMAC-SHA256 signed challenge token (`createCaasOtpChallenge`) to prevent client tampering.

- **Observed Live Outcome (`amount: "5.00"`, HTTP 200 — OTP Dispatched)**:
```json
{
  "timeStamp": "2026-12-18T03:31:12.556+06:00",
  "externalTrxId": "17975430715521600",
  "statusDetail": "Request successfully proceed. OTP will send to user.",
  "requestCorrelator": "88019122416001797543072596185360",
  "internalTrxId": "9121803314970641",
  "statusCode": "P1003"
}
```
*(Note: On `APP_019260`, `amount: "5.00"` is the active provisioned CaaS tariff tier that dispatches the charging OTP with `P1003`; unprovisioned denominations such as `"1.00"` or `"50.00"` require portal tariff enablement or `APPLINK_CAAS_MONTHLY_AMOUNT` override in `.env`, returning `E1601` until configured in the AppLink portal.)*

**1B. CaaS OTP Verification (`POST https://api.applink.com.bd/caas/otp/verify`)**
- Implemented in: `createAppLinkCaasVerifyPayload` & `inspectAppLinkCaasVerifyResponse` ([subscription.mjs](subscription.mjs)) and `POST /api/subscription/otp/verify` ([server.mjs](server.mjs)).
- Request Body:
```json
{
  "applicationId": "APP_019260",
  "password": "<APPLINK_API_KEY>",
  "referenceNo": "88019122416001797543072596185360",
  "otp": "<subscriber_entered_otp>",
  "sourceAddress": "tel:8801912241600"
}
```
- Handling: Verifies `statusCode.startsWith('S')`, marks challenge salt in `consumedOtpChallenges` (one-time replay protection), enforces 5-attempt cap + immediate invalidation on `E1851` (expired OTP), and issues an `HttpOnly` signed `medinova_session` cookie.

**1C. Inbound CaaS Charging Notification (`POST /api/caas/chargingNotification`)**
- Implemented in [server.mjs](server.mjs): Logs settled transaction telemetry (`statusCode`, `externalTrxId`, `paidAmount`, `currency`, `statusDetail`) and returns `{ "statusCode": "S1000", "received": true }`.
- Observed EC2 server log entry: `[AppLink] /caas/chargingNotification received: statusCode=S1000 externalTrxId=826194735 paidAmount=5.00 currency=BDT statusDetail="Test notification"`.

---

#### API 2 — Subscription API

**2A. Subscriber Base Count (`POST https://api.applink.com.bd/subscription/query-base`)**
- Request Body: `{ "applicationId": "APP_019260", "password": "<APPLINK_API_KEY>" }`
- **Observed Live Outcome (HTTP 200)**:
```json
{
  "baseSize": "0",
  "statusDetail": "Success",
  "version": "1.0",
  "statusCode": "S1000"
}
```

**2B. Subscriber Status & Last Charge Lookup (`POST https://api.applink.com.bd/subscription/getSubscriberChargingInfo`)**
- Implemented in: `createAppLinkSubscriptionInfoPayload` & `inspectAppLinkSubscriptionInfoResponse` ([subscription.mjs](subscription.mjs)) and exposed via `POST /api/subscription/status` ([server.mjs](server.mjs)).
- Request Body:
```json
{
  "applicationId": "APP_019260",
  "password": "<APPLINK_API_KEY>",
  "subscriberIds": ["tel:8801912241600"]
}
```
- **Observed Live AppLink Response (HTTP 200 — Historical Charge Record Verified)**:
```json
{
  "subscriberInfo": [
    {
      "subscriptionStatus": "UNREGISTERED",
      "subscriberId": "tel:8801912241600",
      "statusDetail": "Request was successfully processed.",
      "lastChargedAmount": "1.00 BDT",
      "lastChargedDate": "2026-12-17 18:35:31",
      "statusCode": "S1000"
    }
  ],
  "statusDetail": "Request was successfully processed.",
  "version": "1.0",
  "statusCode": "S1000"
}
```
- **Observed Live MediNova Gateway Response (`POST /medinova-api/api/subscription/status`, HTTP 200)**:
```json
{
  "authenticated": false,
  "pendingConfirmation": true,
  "flow": "subscription_confirm",
  "plan": "daily",
  "statusCode": "S1000",
  "subscriptionStatus": "UNREGISTERED",
  "statusDetail": "Subscription is not active yet. Confirm the SMS/USSD prompt on your Banglalink phone, then check again."
}
```
  *(Note: `inspectAppLinkSubscriptionInfoResponse` supports both `subscriberInfo` returned by the live API and `destinationResponses` from the portal spec, automatically granting session access as soon as `subscriptionStatus` transitions to `REGISTERED` or `TRIAL`.)*

**2C. Opt-In & Opt-Out (`POST https://api.applink.com.bd/subscription/send`)**
- Implemented in: `createAppLinkSubscriptionSendPayload` & `inspectAppLinkSubscriptionSendResponse` ([subscription.mjs](subscription.mjs)); sends `action: "1"` on subscribe and `action: "0"` on `POST /api/subscription/unsubscribe` when `session.plan === 'daily'`.
- Request Body:
```json
{
  "applicationId": "APP_019260",
  "password": "<APPLINK_API_KEY>",
  "subscriberId": "tel:8801912241600",
  "action": "1"
}
```
- **Observed Live Outcome (`tel:8801912241600`, HTTP 200 — Operator Double Opt-In Flow Triggered)**:
```json
{
  "subscriptionStatus": "PENDING CONFIRMATION",
  "statusDetail": "User confirmation required for subscription.",
  "version": "1.0",
  "statusCode": "E1338"
}
```
  MediNova handles `E1338` smoothly by creating an HMAC-signed confirmation challenge and transitioning the UI to **Confirm subscription** with a `Check subscription status` action (`/api/subscription/status`), while automatically unlocking access on arrival of either an active `/subscription/getSubscriberChargingInfo` status or an inbound `/api/subscription/notify` webhook.

**2D. Inbound Subscription Lifecycle Callback (`POST /api/subscription/notify`)**
- Implemented in [server.mjs](server.mjs): Accepts `{ subscriberId, frequency, status, timeStamp }`, updates the in-memory `subscriptionNotifications` cache, logs masked subscriber telemetry (`maskSubscriberPhone`), and acknowledges with `{ "statusCode": "S1000", "statusDetail": "Request was successfully processed" }`.

---

#### API 3 — SMS API

**3A. Outbound SMS (`POST https://api.applink.com.bd/sms/send`)**
- Verified Live Request (AppLink SMS v1.0, canonical `tel:880...` without `+`):
```json
{
  "applicationId": "APP_019260",
  "password": "<APPLINK_API_KEY>",
  "version": "1.0",
  "message": "MediNova live SMS API test confirmation.",
  "destinationAddresses": ["tel:8801912241600"],
  "deliveryStatusRequest": "0",
  "encoding": "0"
}
```
- **Observed Live Outcome (`tel:8801912241600`, HTTP 200)**:
```json
{
  "destinationResponses": [
    {
      "timeStamp": "20261218033049",
      "address": "tel:8801912241600",
      "messageId": "1121803300490467",
      "statusDetail": "Subscriber is not registered to use this application.",
      "statusCode": "E1365"
    }
  ],
  "requestId": "1121803300490467",
  "statusDetail": "Subscriber is not registered to use this application.",
  "version": "1.0",
  "statusCode": "E1365"
}
```
- **Integration Design**: AppLink's SMS endpoint allocates a `messageId` and enforces subscriber registration (`E1365` when currently `UNREGISTERED`), and expects `tel:88019...` rather than `tel:+88019...`. MediNova therefore channels initial onboarding OTPs and double opt-in confirmation through the **CaaS** (`/caas/direct/debit`) and **Subscription** (`/subscription/send`) APIs, reserving `/sms/send` for opted-in (`REGISTERED`) educational alerts.

---

### 4. Telecom Security, Idempotency & Session Architecture

- **Credential Isolation**: AppLink `applicationId` and `password` never leave Node.js (`server.mjs` / `subscription.mjs`).
- **Signed Stateless + Stateful Challenges**: CaaS (`createCaasOtpChallenge`) and pending Subscription confirmations (`createSubscriptionPendingChallenge`) are HMAC-SHA256 signed with `SUBSCRIPTION_SESSION_SECRET`, verified via `crypto.timingSafeEqual`, bound to a 10-minute TTL (`otpChallengeLifetimeMs`), and guarded against OTP replay via `consumedOtpChallenges`.
- **Rate Limiting & Input Normalization**: `normalizeSubscriptionPhone` enforces valid 10-digit `019XXXXXXXX` Banglalink MSISDNs and rejects non-Banglalink inputs (`HTTP 400`). OTP/subscription requests are rate-limited to 3 requests per 15 minutes per subscriber.
- **PII-Safe Diagnostics**: `logAppLinkFailure` and `maskSubscriberPhone` strip leading digits (`***1600`) and omit OTPs and secrets from `journald` logs while preserving `httpStatus`, `scope` (`main` vs `destination`), `statusCode`, and `statusDetail`.

---

## Data Model & Entity-Relationship Diagram

```mermaid
erDiagram
    SUBSCRIBER ||--o{ SUBSCRIPTION_SESSION : holds
    BILLING_PLAN ||--o{ SUBSCRIPTION_SESSION : governs
    SUBSCRIBER ||--o{ CAAS_OR_SUB_CHALLENGE : initiates
    CAAS_OR_SUB_CHALLENGE ||--o| CAAS_CHARGING_NOTIFICATION : settles
    SUBSCRIPTION_SESSION ||--o{ CLINICAL_CASE : unlocks
    SUBSCRIPTION_SESSION ||--o{ DISCUSSION_SESSION : unlocks
    SUBSCRIPTION_SESSION ||--o{ ASSESSMENT_SUBMISSION : submits
    SUBSCRIPTION_SESSION ||--o{ CPR_PRACTICE_SESSION : accesses
    CLINICAL_CASE ||--o{ LAB_AND_MEDICATION_ORDER : receives

    SUBSCRIBER {
        string msisdn_tel "tel:88019XXXXXXXX or bypass:6767"
        string subscription_status "REGISTERED | UNREGISTERED | TRIAL | REG_PENDING"
        string number_type "prepaid | postpaid"
        string last_charged_amount
        string last_charged_date
    }
    BILLING_PLAN {
        string plan_id "daily | monthly"
        string api_method "subscription | caas"
        string amount_bdt "5.00 | 50.00"
        int duration_days "1 | 30"
    }
    CAAS_OR_SUB_CHALLENGE {
        string challenge_id "base64url.hmac_sha256"
        string mode "caas | subscription"
        string salt
        string reference_no "CaaS requestCorrelator"
        int expires_at_ms
        int attempts
        boolean consumed
    }
    CAAS_CHARGING_NOTIFICATION {
        string external_trx_id
        string internal_trx_id
        string reference_id
        string paid_amount
        string balance_due
        string status_code "S1000 | E* | P*"
    }
    SUBSCRIPTION_SESSION {
        string session_token "HttpOnly cookie (base64url.hmac_sha256)"
        string phone_suffix
        string plan_id
        int expires_at_sec "30 days TTL"
    }
    CLINICAL_CASE {
        string case_id
        string title
        string category
        string acuity "urgent | routine"
        string source "curated | ai_generated | pdf_grounded"
    }
    LAB_AND_MEDICATION_ORDER {
        string order_id
        string order_type "lab | medication"
        string item_name
        string rationale
    }
    DISCUSSION_SESSION {
        string session_id
        string source_pdf_chunks
        string doctor_panel_turns "3 specialist personas + literature"
    }
    ASSESSMENT_SUBMISSION {
        string submission_id
        string modality "openi_image | openi_wound | hl7_fhir_cbc"
        string learner_answer
        string feedback_summary
    }
    CPR_PRACTICE_SESSION {
        string session_id "On-device ephemeral"
        int compression_count
        float rolling_cpm "60 / avg_interval_sec"
        boolean arms_straight
        boolean shoulders_aligned
        boolean bangla_voice_enabled
    }
```

---

## Clinical Education & First-Aid Feature Suite

### For General Public & First Responders — Bangla CPR Camera Coach

Implemented in [lib/cpr_coach_logic.dart](lib/cpr_coach_logic.dart) and [lib/cpr_coach_screen.dart](lib/cpr_coach_screen.dart), enabling anyone with an Android smartphone to practice adult chest compressions with zero external backend, zero video upload, and spoken feedback in clear Bangla.

| Capability | Technical Implementation | Target / Rule Source |
| :--- | :--- | :--- |
| **On-Device Landmark Tracking** | `mediapipe_vision` `PoseLandmarker` (`pose_landmarker_lite.task`, 33 pose landmarks) + `HandLandmarker` (`hand_landmarker.task`, 21 hand landmarks per hand) in `RunningMode.liveStream` fed by downsampled YUV420/BGRA camera frames | On-device inference (no frames leave device) |
| **VISIOCPR Cycle Detection** | Median-of-3 spike rejection + exponential smoothing (`alpha = 0.55`) + valley-to-peak stroke gating with shoulder-span dynamic amplitude minimum & `260 ms` refractory filter to suppress tremor/double-bounces | Li & Lu (2026), *Sensors* 26(11):3388 (`VISIOCPR`) |
| **Rolling Compression Cadence** | Computes `CPM = 60 / avg_interval_sec` over a 6-cycle rolling window (clears if paused `> 2.5s`) against **100–120 CPM** adult target with Green / Yellow / Red status banner | 2025 AHA & ERC Adult BLS Guidelines |
| **Visibility-Gated Posture** | Evaluates elbow angle (`>= 155°` from shoulder-elbow-wrist) and shoulder alignment above hands only when landmark visibility `>= 0.5`; reports occlusion (`poorTracking`) instead of guessing | VISIOCPR collaborative feedback rules |
| **Bangla Voice Coaching** | Checks `flutter_tts` for `bn-BD` voice availability on startup; falls back automatically to **10 bundled Bangla `.mp3` clips** (`assets/cpr_audio/`) if absent (never falls back to English). Enforces `1.2s` persistence, priority order, mute toggle, and `>= 10s` cooldown between repeated corrections | 10 mandatory Bangla prompts (`সিপিআর অনুশীলন শুরু করুন।`, etc.) |
| **Clinical Transparency** | Displays `5–6 cm` depth, full chest recoil, and `30:2` compression-to-breath ratio strictly as training targets explicitly marked **not camera-verified** on monocular camera footage; carries adult-only & non-emergency warning | Safety & medical device disclaimer |

---

### For Medical Students — Clinical Training Modules

| Feature Module | Source File(s) | Usability & Technical Highlights |
| :--- | :--- | :--- |
| **1. Clinical Interview Practice** | [lib/feature_screens.dart](lib/feature_screens.dart) (`PracticeScreen`), `server.mjs` (`/api/cases`, `/api/cases/generate`, `/api/labs/order`, `/api/medications/order`) | Interactive fictional patient history-taking with text input + `speech_to_text` voice questions + `flutter_tts` patient audio, simulated lab/medicine orders, and evidence-cited debriefs |
| **2. AI Doctor Roundtable & Literature** | [lib/feature_screens.dart](lib/feature_screens.dart) (`DiscussionScreen`), `discussion.mjs`, `server.mjs` (`/api/discussions*`, `/api/research/arxiv`) | Upload de-identified PDFs, consult a three-doctor AI panel grounded in retrieved document chunks, and search live peer-reviewed articles from **PubMed** (`eutils.ncbi.nlm.nih.gov`), **OpenAlex**, and **arXiv** |
| **3. PDF Case Builder (With OCR)** | [lib/feature_screens.dart](lib/feature_screens.dart) (`MaterialCaseScreen`), [lib/pdf_materials.dart](lib/pdf_materials.dart) | Multi-PDF picker (up to 3 PDFs / 25 MB), selectable text extraction (`syncfusion_flutter_pdf`), and on-device Tesseract OCR (`tesseract_ocr` + `eng.traineddata` via `pdfx` page rendering) to generate custom patient scenarios |
| **4. Coswara Respiratory Audio Lab** | [lib/coswara_screen.dart](lib/coswara_screen.dart) (`CoswaraScreen`) | Streams real cough and breathing recordings directly from Hugging Face Dataset Viewer (`zzzzquq/coswara-data`, `audio` & `metadata` splits) via `audioplayers` with filter pills, pagination, and educational symptom/COVID metadata |
| **5. GenECG 12-Lead ECG Atlas** | [lib/genecg_screen.dart](lib/genecg_screen.dart) (`GenEcgScreen`) | Browses `edcci/GenECG` Dataset A (clean) and Dataset B (imperfect ECGs) with automatic `/rows` -> `/first-rows` -> Hugging Face Hub tree fallback, `InteractiveViewer` zoom, PTB-XL IDs, and original labels |
| **6. Wound Assessment Training** | [lib/wound_screen.dart](lib/wound_screen.dart) (`WoundAssessmentBrowserScreen`, `WoundDetailScreen`) | Queries **NIH Open-i** (`https://openi.nlm.nih.gov/api/search`) across 6 wound categories (`surgical`, `diabetic foot`, `pressure`, `burns`, `chronic`, `infected`), featuring student assessment-before-reveal, MeSH/problem tags, and CC license attribution |
| **7. Medical Image & HL7 FHIR Labs** | [lib/feature_screens.dart](lib/feature_screens.dart) (`ImageAssessmentScreen`, `ReportAssessmentScreen`), `fhir-report.mjs`, `openi.mjs` | Radiology/clinical image interpretation with NIH Open-i + AI critique, and HL7 FHIR CBC `DiagnosticReport` interpretation against reference ranges |

---


---

## MediNova — Application Screenshots

<p align="center">
  <img src="features/03f3ac9d-223f-4a9e-bcdb-219d4fd368d0.jpg" width="30%" />
  <img src="features/4f16cd2c-bbf3-483e-a87a-3421a28a0a29.jpg" width="30%" />
  <img src="features/d2e94c26-ac88-4fb1-b500-e097b847695c.jpg" width="30%" />
</p>

<p align="center">
  <img src="features/e73becc3-6389-44f8-b34e-c404893754c7.jpg" width="30%" />
  <img src="features/f33f907a-e1cc-4278-a143-1bf362c1bb1e.jpg" width="30%" />
  <img src="features/f4870a15-c2e3-4ef5-b112-dced928ca869.jpg" width="30%" />
</p>

<p align="center">
  <i>MediNova mobile application — Clinical simulation, medical learning, diagnostic practice and first-aid training.</i>
</p>


## Backend REST API Reference

Served via `http://18.212.97.50/medinova-api/api/*` (proxied to `127.0.0.1:8787`). All `/api/*` endpoints except `/api/health`, `/api/subscription/*` public routes, and inbound AppLink callbacks require a valid `medinova_session` cookie.

| Route | Method | Auth | Downstream Provider | Purpose |
| :--- | :---: | :---: | :--- | :--- |
| `/api/health` | `GET` | Public | Env check | Reports API readiness (`groq`, `claude`, `applink`) |
| `/api/subscription/session` | `GET` | Public | Local HMAC | Validates active session cookie (`authenticated`, `plan`, `phoneSuffix`) |
| `/api/subscription/otp/request` | `POST` | Public | AppLink Subscription / CaaS | Handles `6767` bypass, `daily` (`/subscription/send`), or `monthly` (`/caas/direct/debit`) |
| `/api/subscription/otp/verify` | `POST` | Public | AppLink CaaS | Verifies CaaS OTP via `/caas/otp/verify` and sets 30-day session cookie |
| `/api/subscription/status` | `POST` | Public | AppLink Subscription | Polls `/subscription/getSubscriberChargingInfo` (+ notify cache) |
| `/api/subscription/notify` | `POST` | Callback | AppLink Inbound | Receives `REGISTERED` / `UNREGISTERED` lifecycle pushes |
| `/api/caas/chargingNotification` | `POST` | Callback | AppLink Inbound | Receives final CaaS settlement (`paidAmount`, `balanceDue`, `statusCode`) |
| `/api/subscription/unsubscribe` | `POST` | Session | AppLink Subscription | Sends `action: "0"` for daily subscribers or signs out CaaS users |
| `/api/subscription/logout` | `POST` | Public | Local | Clears `medinova_session` cookie |
| `/api/cases`, `/api/cases/generate`, `/api/cases/from-material` | `GET`/`POST` | Session | Groq | Lists curated cases or generates AI/PDF-grounded clinical cases |
| `/api/labs/order`, `/api/medications/order` | `POST` | Session | Local / Session state | Records simulated diagnostic & prescription orders |
| `/api/discussions`, `/api/discussions/generate`, `/api/discussions/respond` | `POST` | Session | Groq | Runs 3-doctor AI roundtable discussion over uploaded material |
| `/api/research/arxiv` | `GET` | Session | PubMed / OpenAlex / arXiv | Multi-source biomedical literature search with XML/JSON parsing |
| `/api/image-assessment/search`, `/api/image-assessment/submit` | `GET`/`POST` | Session | NIH Open-i + Groq | Fetches clinical images and evaluates student interpretations |
| `/api/report-assessment/sample`, `/api/report-assessment/submit` | `GET`/`POST` | Session | HL7 FHIR + Groq | Loads sample CBC `DiagnosticReport` and scores interpretation |

---

## Technology Stack & Repository Structure

- **Mobile Framework**: Flutter `3.44.2` / Dart SDK `^3.12.2`
- **Key Flutter Packages** ([pubspec.yaml](pubspec.yaml)): `http`, `flutter_secure_storage`, `camera`, `mediapipe_vision`, `flutter_tts`, `audioplayers`, `speech_to_text`, `syncfusion_flutter_pdf`, `pdfx`, `tesseract_ocr`, `file_picker`, `url_launcher`
- **Backend Runtime**: Node.js ESM (`node:http`, `node:crypto`, `node:fs`) managed on EC2 via `systemd` (`medinova-api`)

```text
d:\medinova_app\
├── README.md
├── pubspec.yaml                  # Flutter dependencies, MediaPipe task hooks, & bundled asset dirs
├── server.mjs                    # Node.js EC2 API server (AppLink auth, Groq AI, PubMed/Open-i/FHIR)
├── subscription.mjs              # Banglalink AppLink CaaS + Subscription payload builders & HMAC tokens
├── assets/
│   ├── mediapipe/                # pose_landmarker_lite.task (5.5 MB), hand_landmarker.task (7.5 MB)
│   ├── cpr_audio/                # 10 prerecorded Bangla fallback coaching MP3 clips
│   └── tessdata/                 # eng.traineddata + tessdata_config.json for offline PDF OCR
├── android/app/
│   ├── build.gradle.kts          # minSdk >= 28 for MediaPipe runtime compatibility
│   └── src/main/AndroidManifest.xml  # INTERNET, RECORD_AUDIO, CAMERA + networkSecurityConfig
├── lib/
│   ├── main.dart                 # App bootstrap, SubscriptionAccessScreen (5 Tk vs 50 Tk), Home shell
│   ├── api_client.dart           # HTTP client with EC2 base URL & secure cookie persistence
│   ├── feature_screens.dart      # Interview Practice, 3-Doctor Discussion, Image/FHIR Lab, PDF Builder
│   ├── pdf_materials.dart        # PDF file picker, Syncfusion text extractor, & Tesseract OCR pipeline
│   ├── coswara_screen.dart       # Hugging Face Coswara cough audio browser & player
│   ├── genecg_screen.dart        # Hugging Face GenECG 12-lead ECG atlas & zoomable viewer
│   ├── wound_screen.dart         # NIH Open-i wound assessment browser & student evaluation flow
│   ├── cpr_coach_logic.dart      # Pure-Dart VISIOCPR signal filter, peak/valley CPM & Bangla state engine
│   └── cpr_coach_screen.dart     # Live camera, MediaPipe landmarks painter, & Bangla TTS/audio coach
└── test/
    └── widget_test.dart          # 13 unit & widget tests (auth plans, Coswara, GenECG, Open-i, CPR)
```

---

## Installation, Build & Deployment

### 1. Flutter Mobile Client (Local Development & Android Build)

```powershell
# 1. Install dependencies & bundle official MediaPipe Vision models
flutter pub get
dart run mediapipe_core:bundle_models

# 2. Verify code analysis & tests
dart analyze
flutter test --no-pub

# 3. Run on a physical Android 9+ (API 28+) device pointing to the EC2 backend
flutter run --dart-define=API_BASE_URL=http://18.212.97.50/medinova-api/api

# 4. Build Debug or 64-bit Release APK
flutter build apk --debug --dart-define=API_BASE_URL=http://18.212.97.50/medinova-api/api
flutter build apk --release --target-platform android-arm64 --dart-define=API_BASE_URL=http://18.212.97.50/medinova-api/api
```

### 2. EC2 Backend Environment & Service Management (`/opt/medinova/backend`)

Required keys in `/opt/medinova/backend/.env` (never commit `.env` to source control):
- `APPLINK_APPLICATION_ID`, `APPLINK_API_KEY` (provisioned AppLink credentials)
- `SUBSCRIPTION_SESSION_SECRET` (>= 32-character random secret for HMAC cookies/challenges)
- `APPLINK_CAAS_AMOUNT` / `APPLINK_CAAS_MONTHLY_AMOUNT` (optional overrides; default `50.00` for monthly CaaS)
- `GROQ_API_KEY` (plus optional backups), `GROQ_MODEL`, `APP_ORIGIN`, `API_PORT` (`8787`)

Make sure your AppLink Developer Portal configuration for `APP_019260` has:
1. EC2 outbound IPv4 allowlisted (`E1303` occurs if IP changes).
2. CaaS Charging Notification URL -> `http://18.212.97.50/medinova-api/api/caas/chargingNotification`.
3. Subscription Notification URL -> `http://18.212.97.50/medinova-api/api/subscription/notify`.

---

## Verification Status & Clinical Safety Disclaimers

- **Automated Verification (`dart analyze` & `flutter test --no-pub`)**: Static analysis passes with zero issues, and all **13 unit & widget tests** pass (covering dual-plan `SubscriptionAccessScreen`, Coswara, GenECG, NIH Open-i wounds, VISIOCPR signal/rate/cooldown math, and Bangla CPR UI).
- **Live Backend Health**: `GET http://18.212.97.50/medinova-api/api/health` returns `{"status":"ok","configured":true,"providers":{"groq":true,"claude":false,"applink":true}}`.
- **Cleartext HTTP Notice**: [AndroidManifest.xml](android/app/src/main/AndroidManifest.xml) uses `@xml/network_security_config` permitting cleartext HTTP for the development EC2 IP endpoint (`18.212.97.50`). Enable HTTPS/TLS before public release.
- **Educational & Non-Diagnostic Disclaimer**: Clinical simulations, Coswara respiratory recordings, GenECG labels, Open-i wound cases, and the Bangla CPR Camera Coach are **strictly for educational practice and training**. Ordinary smartphone cameras cannot accurately measure `5–6 cm` chest compression depth or complete chest recoil; both are labeled as *not camera-verified*. MediNova does not replace certified medical instruction, clinical diagnosis, or emergency medical services.

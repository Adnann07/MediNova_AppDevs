# MediNova Flutter app

This Flutter app calls the MediNova API on the existing Amplify EC2 instance.
AppLink and AI provider credentials remain in the API server environment; they
are not bundled in the Android app.

## Run on Android

```powershell
flutter pub get
flutter run --dart-define=API_BASE_URL=http://18.212.97.50/medinova-api/api
```

Build a debug APK:

```powershell
flutter build apk --debug --dart-define=API_BASE_URL=http://18.212.97.50/medinova-api/api
```

Build a smaller release APK for 64-bit Android phones:

```powershell
flutter build apk --release --target-platform android-arm64 --dart-define=API_BASE_URL=http://18.212.97.50/medinova-api/api
```

The Android APK uses English-only Tesseract OCR for scanned PDFs. The English
model (`assets/tessdata/eng.traineddata`) is from [tessdata_fast](https://github.com/tesseract-ocr/tessdata_fast)
and is licensed under Apache 2.0; selectable PDF text is still extracted
directly without OCR.

The Android manifest allows cleartext HTTP to match the currently available
EC2 endpoint. **HTTP does not encrypt phone numbers, OTPs, or session cookies.**
Use only a trusted network until the API is served over HTTPS; avoid submitting
real account information over public Wi-Fi. Do not copy AppLink credentials into
Flutter source or app build settings.

The server must publish `/medinova-api/` through Apache to the API listening on
`127.0.0.1:8787`. The EC2 instance's outbound address must remain allowlisted by
AppLink. Its current public IPv4 is auto-assigned and can change if the instance
is stopped.

## CaaS status

**CaaS is working.** A verification call to
`POST http://18.212.97.50/medinova-api/api/subscription/otp/request` for
`+8801912241600` succeeded:

- **HTTP status:** `200`
- **`statusCode`:** `P1003`
- **`statusDetail`:** `Request successfully proceed. OTP will send to user.`
- **`challengeId`:** not returned

## Features

- AppLink OTP sign-up/sign-in, recurring-price consent, sign-out, and unsubscribe.
- Fictional patient interview, simulated tests and medication orders, and debrief.
- PDF-grounded scientific discussion and case generation with selectable-text extraction and on-device OCR.
- Spoken patient questions and voice playback.
- Open-i image interpretation and HL7 FHIR CBC report practice.

PDF text extraction and OCR run on-device; extracted pages are uploaded to the
API for temporary indexing and relevant excerpts may be sent to the configured
AI provider. Use de-identified educational material only. The app is for
educational practice, not patient diagnosis or treatment.

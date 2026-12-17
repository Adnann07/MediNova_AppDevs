import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:medinova_app/api_client.dart';
import 'package:medinova_app/coswara_screen.dart';
import 'package:medinova_app/cpr_coach_logic.dart';
import 'package:medinova_app/cpr_coach_screen.dart';
import 'package:medinova_app/genecg_screen.dart';
import 'package:medinova_app/main.dart';
import 'package:medinova_app/wound_screen.dart';

void main() {
  testWidgets('shows the MediNova connection state on launch', (tester) async {
    await tester.pumpWidget(const MediNovaApp());

    expect(find.text('Connecting to MediNova'), findsOneWidget);
  });

  test('CoswaraService builds expected Hugging Face Dataset Viewer URLs', () {
    final service = CoswaraService(client: MockClient((_) async => http.Response('{}', 200)));
    addTearDown(service.close);

    expect(
      service.buildAudioUri(filter: CoswaraAudioFilter.all, offset: 0, length: 10).toString(),
      'https://datasets-server.huggingface.co/rows?dataset=zzzzquq%2Fcoswara-data&config=audio&split=train&offset=0&length=10',
    );
    expect(
      service.buildAudioUri(filter: CoswaraAudioFilter.coughAll, offset: 10, length: 10).path,
      '/filter',
    );
  });

  test('CoswaraService parses audio rows and enriches reported symptoms from metadata', () async {
    final client = MockClient((request) async {
      if (request.url.queryParameters['config'] == 'audio') {
        return http.Response(
          jsonEncode({
            'num_rows_total': 3600,
            'rows': [
              {
                'row_idx': 0,
                'row': {
                  'participant_id': 'p1234567890',
                  'audio_type': 'cough-heavy',
                  'audio': [
                    {
                      'src': 'https://datasets-server.huggingface.co/cached-assets/sample.wav',
                      'type': 'audio/wav',
                    },
                  ],
                  'quality_score': 2,
                  'record_date': '2021-07-17',
                  'covid_status': 'positive_mild',
                  'age': 34,
                  'gender': 'female',
                  'test_status': 'p',
                  'vacc': 'y',
                  'country': 'India',
                },
              },
            ],
          }),
          200,
        );
      }
      if (request.url.queryParameters['config'] == 'metadata') {
        return http.Response(
          jsonEncode({
            'rows': [
              {
                'row_idx': 0,
                'row': {
                  'id': 'p1234567890',
                  'cough': true,
                  'fever': true,
                  'cold': null,
                  'asthma': true,
                },
              },
            ],
          }),
          200,
        );
      }
      return http.Response('{"error":"Unexpected request"}', 404);
    });

    final service = CoswaraService(client: client);
    addTearDown(service.close);

    final page = await service.fetchRecordings(
      filter: CoswaraAudioFilter.coughAll,
      offset: 0,
    );

    expect(page.totalRows, 3600);
    expect(page.metadataLoaded, isTrue);
    expect(page.recordings, hasLength(1));
    final rec = page.recordings.first;
    expect(rec.audioType, 'cough-heavy');
    expect(rec.audioUrl, 'https://datasets-server.huggingface.co/cached-assets/sample.wav');
    expect(rec.effectiveCovidStatus, 'positive_mild');
    expect(rec.reportedSymptoms, ['Cough', 'Fever']);
    expect(rec.reportedConditions, ['Asthma']);
  });

  testWidgets('CoswaraScreen displays recordings, symptoms, disclaimer, and pagination', (tester) async {
    var shouldFail = true;
    final requestedOffsets = <int>[];

    final client = MockClient((request) async {
      if (request.url.queryParameters['config'] == 'audio') {
        if (shouldFail) {
          return http.Response('{"error":"Temporary dataset outage"}', 503);
        }
        final offset = int.parse(request.url.queryParameters['offset'] ?? '0');
        requestedOffsets.add(offset);
        return http.Response(
          jsonEncode({
            'num_rows_total': 20,
            'rows': [
              {
                'row_idx': offset,
                'row': {
                  'participant_id': 'part_$offset',
                  'audio_type': offset == 0 ? 'cough-heavy' : 'cough-shallow',
                  'audio': [
                    {
                      'src': 'https://datasets-server.huggingface.co/cached-assets/row_$offset.wav',
                      'type': 'audio/wav',
                    },
                  ],
                  'quality_score': 2,
                  'record_date': '2021-08-01',
                  'covid_status': offset == 0 ? 'positive_mild' : 'healthy',
                  'age': 41,
                  'gender': 'male',
                  'country': 'India',
                },
              },
            ],
          }),
          200,
        );
      }
      return http.Response(
        jsonEncode({
          'rows': [
            {
              'row_idx': 0,
              'row': {'id': 'part_0', 'cough': true, 'ftg': true},
            },
          ],
        }),
        200,
      );
    });

    final service = CoswaraService(client: client);
    addTearDown(service.close);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: CoswaraScreen(service: service)),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('Temporary dataset outage'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);

    shouldFail = false;
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();

    expect(find.text('cough-heavy'), findsOneWidget);
    expect(find.text('COVID positive (mild)'), findsOneWidget);
    expect(find.text('Cough'), findsOneWidget);
    expect(find.text('Fatigue'), findsOneWidget);
    expect(find.textContaining('not as confirmed clinical diagnoses'), findsOneWidget);
    expect(requestedOffsets, [0]);

    await tester.ensureVisible(find.text('Next 10'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Next 10'));
    await tester.pumpAndSettle();

    expect(requestedOffsets, [0, 10]);
    expect(find.text('cough-shallow'), findsOneWidget);
  });

  test('GenEcgService builds expected URLs and falls back from 501 /rows to /first-rows and Hub tree', () async {
    final client = MockClient((request) async {
      if (request.url.path == '/info') {
        return http.Response(
          jsonEncode({
            'dataset_info': {
              'default': {
                'features': {
                  'label': {
                    'names': ['00000', '01000'],
                  },
                },
              },
            },
          }),
          200,
        );
      }
      if (request.url.path == '/rows') {
        return http.Response('{"error":"Job manager crashed"}', 501);
      }
      if (request.url.path == '/first-rows') {
        return http.Response(
          jsonEncode({
            'rows': [
              {
                'row_idx': 0,
                'row': {
                  'image': {
                    'src':
                        'https://huggingface.co/datasets/edcci/GenECG/resolve/main/Dataset_A_ECGs_without_imperfections/00000/00001_hr_1R.png',
                    'width': 1397,
                    'height': 1029,
                  },
                  'label': 0,
                },
              },
            ],
          }),
          200,
        );
      }
      if (request.url.path.contains('/tree/main/Dataset_B_ECGs_with_imperfections/01000')) {
        return http.Response(
          jsonEncode([
            {
              'type': 'file',
              'path': 'Dataset_B_ECGs_with_imperfections/01000/01001_hr_1R.png',
              'size': 122880,
            },
          ]),
          200,
        );
      }
      return http.Response('{"error":"Not found"}', 404);
    });

    final service = GenEcgService(client: client);
    addTearDown(service.close);

    expect(
      service.buildRowsUri(offset: 0, length: 10).toString(),
      'https://datasets-server.huggingface.co/rows?dataset=edcci%2FGenECG&config=default&split=train&offset=0&length=10',
    );

    final previewPage = await service.fetchRecords(
      subset: GenEcgSubset.viewerDefault,
      offset: 0,
    );
    expect(previewPage.records, hasLength(1));
    expect(previewPage.records.first.ecgId, '00001');
    expect(previewPage.records.first.labelCode, '00000');
    expect(previewPage.records.first.width, 1397);
    expect(previewPage.records.first.height, 1029);

    final hubPage = await service.fetchRecords(
      subset: GenEcgSubset.datasetB,
      batchCode: '01000',
      offset: 0,
    );
    expect(hubPage.records, hasLength(1));
    expect(hubPage.records.first.ecgId, '01001');
    expect(hubPage.records.first.labelCode, '01000');
    expect(hubPage.records.first.labelIndex, 1);
    expect(hubPage.records.first.subsetName, contains('Dataset B'));
  });

  testWidgets('GenEcgScreen handles error/retry, displays ECG metadata, zoom viewer, and pagination', (tester) async {
    var shouldFail = true;
    final requestedOffsets = <int>[];

    final client = MockClient((request) async {
      if (request.url.path == '/info') {
        return http.Response(
          jsonEncode({
            'dataset_info': {
              'default': {
                'features': {
                  'label': {
                    'names': ['00000'],
                  },
                },
              },
            },
          }),
          200,
        );
      }
      if (request.url.path == '/rows' || request.url.path == '/first-rows') {
        if (shouldFail) {
          return http.Response('{"error":"Viewer temporary failure"}', 500);
        }
        if (request.url.path == '/first-rows') {
          return http.Response('{"error":"Not used"}', 404);
        }
        final offset = int.parse(request.url.queryParameters['offset'] ?? '0');
        requestedOffsets.add(offset);
        return http.Response(
          jsonEncode({
            'num_rows_total': 20,
            'rows': [
              {
                'row_idx': offset,
                'row': {
                  'image': {
                    'src':
                        'https://huggingface.co/datasets/edcci/GenECG/resolve/main/Dataset_A_ECGs_without_imperfections/00000/0000${offset + 1}_hr_1R.png',
                    'width': 1397,
                    'height': 1029,
                  },
                  'label': 0,
                },
              },
            ],
          }),
          200,
        );
      }
      return http.Response('{"error":"Unexpected"}', 404);
    });

    final service = GenEcgService(client: client);
    addTearDown(service.close);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: GenEcgScreen(service: service)),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('Viewer temporary failure'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);

    shouldFail = false;
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();

    expect(find.text('Label: 00000 (#0)'), findsOneWidget);
    expect(find.textContaining('PTB-XL ECG ID: 00001'), findsOneWidget);
    expect(find.text('Open zoomable ECG'), findsOneWidget);
    expect(requestedOffsets, [0]);

    await tester.ensureVisible(find.text('Next 10'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Next 10'));
    await tester.pumpAndSettle();

    expect(requestedOffsets, [0, 10]);
    expect(find.textContaining('PTB-XL ECG ID: 000011'), findsOneWidget);
  });

  test('OpenIWoundService requests Open-i search API and resolves image URLs', () async {
    late Uri capturedUri;
    final client = MockClient((request) async {
      capturedUri = request.url;
      return http.Response(
        jsonEncode({
          'min': 1,
          'max': 1,
          'total': 1483,
          'list': [
            {
              'uid': 'PMC12345',
              'title': 'Diabetic Foot Ulcer Debridement',
              'imgLarge': '/imgs/512/10/PMC12345_fig1.png',
              'imgGrid150': '/imgs/150/10/PMC12345_fig1.png',
              'image': {
                'caption': 'Plantar ulcer prior to debridement',
                'mention': 'Hyperkeratotic margin around plantar surface.',
              },
              'MeSH': {
                'major': ['Diabetic Foot', 'Foot Ulcer'],
              },
              'abstract': 'Clinical case report of plantar neuropathic ulcer.',
              'ccLicense': 'by',
            },
          ],
        }),
        200,
      );
    });

    final service = OpenIWoundService(client: client);
    addTearDown(service.close);
    final res = await service.searchWounds(query: 'diabetic foot ulcer', start: 1, count: 10);

    expect(capturedUri.host, 'openi.nlm.nih.gov');
    expect(capturedUri.path, '/api/search');
    expect(capturedUri.queryParameters['query'], 'diabetic foot ulcer');
    expect(capturedUri.queryParameters['m'], '1');
    expect(capturedUri.queryParameters['n'], '10');
    expect(res.total, 1483);
    expect(res.records, hasLength(1));
    expect(
      res.records.first.imageUrl,
      'https://openi.nlm.nih.gov/imgs/512/10/PMC12345_fig1.png',
    );
    expect(res.records.first.diagnoses, containsAll(['Diabetic Foot', 'Foot Ulcer']));
    expect(res.records.first.licenseLabel, 'CC BY');
  });

  testWidgets('WoundAssessmentBrowserScreen lists categories and supports student assessment flow', (tester) async {
    final client = MockClient((request) async {
      return http.Response(
        jsonEncode({
          'min': 1,
          'max': 1,
          'total': 50,
          'list': [
            {
              'uid': 'PMC99999',
              'title': 'Postoperative Surgical Wound Dehiscence',
              'imgLarge': '/imgs/512/1/PMC99999_fig1.png',
              'image': {'caption': 'Midline incision healing'},
              'MeSH': {
                'major': ['Surgical Wound Dehiscence'],
              },
              'abstract': 'Managed with sterile dressing changes.',
            },
          ],
        }),
        200,
      );
    });

    final service = OpenIWoundService(client: client);
    addTearDown(service.close);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: WoundAssessmentBrowserScreen(service: service)),
      ),
    );
    await tester.pumpAndSettle();

    for (final cat in WoundCategory.values) {
      expect(find.text(cat.label), findsOneWidget);
    }
    await tester.ensureVisible(find.text('Midline incision healing'));
    expect(find.text('Midline incision healing'), findsOneWidget);
  });

  test('CprVoicePrompt contains exact required Bangla messages', () {
    expect(CprVoicePrompt.start.banglaText, 'সিপিআর অনুশীলন শুরু করুন।');
    expect(CprVoicePrompt.correctRate.banglaText, 'খুব ভালো! এই গতিতে চালিয়ে যান।');
    expect(CprVoicePrompt.tooSlow.banglaText, 'আপনার চাপ দেওয়ার গতি একটু বাড়ান।');
    expect(CprVoicePrompt.tooFast.banglaText, 'একটু ধীরে চাপ দিন।');
    expect(CprVoicePrompt.straightenArms.banglaText, 'আপনার দুই হাত সোজা রাখুন।');
    expect(CprVoicePrompt.shoulderPosition.banglaText, 'আপনার কাঁধ বুকের ঠিক উপরে রাখুন।');
    expect(
      CprVoicePrompt.poorTracking.banglaText,
      'আপনার হাত ক্যামেরায় স্পষ্ট দেখা যাচ্ছে না। অবস্থান ঠিক করুন।',
    );
    expect(CprVoicePrompt.pause.banglaText, 'অনুশীলন সাময়িকভাবে বন্ধ হয়েছে।');
    expect(CprVoicePrompt.resume.banglaText, 'আবার শুরু করুন।');
    expect(CprVoicePrompt.stop.banglaText, 'অনুশীলন শেষ হয়েছে।');
  });

  test('CprSignalProcessor counts valid ~110 CPM cycles and rejects micro-tremors', () {
    final processor = CprSignalProcessor();

    // Feed 50 frames of micro-jitter (+/- 0.004): must produce 0 compressions.
    for (var i = 0; i < 50; i++) {
      final t = i * 50;
      final jitterY = 0.55 + (i.isEven ? 0.004 : -0.004);
      processor.processFrame(
        CprFrameObservation(
          timestampMs: t,
          handCenters: [CprPoint(x: 0.5, y: jitterY)],
        ),
      );
    }
    expect(processor.compressionCount, 0);

    // Feed 110 CPM sinusoidal chest compressions (period ~545 ms) over 4.0 seconds at 20 fps.
    CprFrameAssessment? latest;
    const periodSec = 60.0 / 110.0;
    for (var t = 3000; t <= 7000; t += 50) {
      final sec = (t - 3000) / 1000.0;
      final y = 0.55 - 0.06 * math.cos(2 * math.pi * sec / periodSec);
      latest = processor.processFrame(
        CprFrameObservation(
          timestampMs: t,
          handCenters: [CprPoint(x: 0.5, y: y)],
          leftShoulder: const CprPoint(x: 0.42, y: 0.25, visibility: 0.9),
          rightShoulder: const CprPoint(x: 0.58, y: 0.25, visibility: 0.9),
          leftElbow: const CprPoint(x: 0.46, y: 0.40, visibility: 0.9),
          rightElbow: const CprPoint(x: 0.54, y: 0.40, visibility: 0.9),
          leftWrist: CprPoint(x: 0.49, y: y, visibility: 0.9),
          rightWrist: CprPoint(x: 0.51, y: y, visibility: 0.9),
        ),
      );
    }

    expect(processor.compressionCount, inInclusiveRange(6, 8));
    expect(latest!.currentCpm, isNotNull);
    expect(latest.currentCpm!, inInclusiveRange(100.0, 120.0));
    expect(latest.rateBand, CprRateBand.inRange);
    expect(latest.indicatorLevel, CprIndicatorLevel.green);
    expect(latest.armsStraight, isTrue);
    expect(latest.shouldersAligned, isTrue);
  });

  test('CprSignalProcessor enforces visibility gating, priority order, and >=10s voice cooldown', () {
    final processor = CprSignalProcessor();

    // Frame with hidden elbows/shoulders: must NOT fabricate false posture failures.
    final hiddenPosture = processor.processFrame(
      const CprFrameObservation(
        timestampMs: 0,
        handCenters: [CprPoint(x: 0.5, y: 0.55)],
      ),
    );
    expect(hiddenPosture.armsStraight, isNull);
    expect(hiddenPosture.shouldersAligned, isNull);

    // Bent arms (< 155 deg) persisted >= 1200ms should speak once and then respect >=10s cooldown.
    final spoken = <(int, CprVoicePrompt)>[];
    for (var t = 1000; t <= 13000; t += 400) {
      final res = processor.processFrame(
        CprFrameObservation(
          timestampMs: t,
          handCenters: const [CprPoint(x: 0.5, y: 0.55)],
          leftShoulder: const CprPoint(x: 0.3, y: 0.2, visibility: 0.95),
          rightShoulder: const CprPoint(x: 0.7, y: 0.2, visibility: 0.95),
          leftElbow: const CprPoint(x: 0.2, y: 0.45, visibility: 0.95),
          rightElbow: const CprPoint(x: 0.8, y: 0.45, visibility: 0.95),
          leftWrist: const CprPoint(x: 0.5, y: 0.55, visibility: 0.95),
          rightWrist: const CprPoint(x: 0.5, y: 0.55, visibility: 0.95),
        ),
      );
      if (res.triggeredVoicePrompt != null) {
        spoken.add((t, res.triggeredVoicePrompt!));
      }
    }

    expect(spoken.length, 2);
    expect(spoken[0].$2, CprVoicePrompt.straightenArms);
    expect(spoken[1].$2, CprVoicePrompt.straightenArms);
    expect(spoken[1].$1 - spoken[0].$1, greaterThanOrEqualTo(10000));
  });

  testWidgets('CprCoachScreen renders Bangla UI, target 100-120 CPM, controls, and non-verified depth notice', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: CprCoachScreen(enableHardware: false)),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('বাংলা সিপিআর কোচ'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('100–120'), 250);
    expect(find.text('100–120'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('শুরু করুন'), 250);
    expect(find.text('শুরু করুন'), findsOneWidget);
    expect(find.text('বিরতি'), findsOneWidget);
    expect(find.text('থামান'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Adult 2025 CPR Guidelines & Transparency'),
      250,
    );
    expect(find.textContaining('not camera-verified'), findsWidgets);
  });

  testWidgets('SubscriptionAccessScreen offers Tk 5/day subscription and Tk 50/month CaaS purchase', (tester) async {
    final recordedRequests = <(String, Map<String, dynamic>)>[];
    final client = MockClient((request) async {
      final path = request.url.path.split('/api/').last;
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      recordedRequests.add((path, body));
      if (path == 'subscription/otp/request' && body['plan'] == 'daily') {
        return http.Response(
          jsonEncode({
            'authenticated': false,
            'pendingConfirmation': true,
            'flow': 'subscription_confirm',
            'plan': 'daily',
            'challengeId': 'sub-challenge-1',
            'statusCode': 'E1338',
            'statusDetail': 'User confirmation required for subscription.',
          }),
          200,
        );
      }
      if (path == 'subscription/status') {
        return http.Response(
          jsonEncode({
            'authenticated': true,
            'plan': 'daily',
            'phoneSuffix': '8969',
          }),
          200,
        );
      }
      if (path == 'subscription/otp/request' && body['plan'] == 'monthly') {
        return http.Response(
          jsonEncode({
            'authenticated': false,
            'flow': 'caas_otp',
            'plan': 'monthly',
            'challengeId': 'caas-challenge-1',
            'statusCode': 'P1003',
            'statusDetail': 'OTP sent for Tk 50 purchase.',
          }),
          200,
        );
      }
      if (path == 'subscription/otp/verify') {
        return http.Response(
          jsonEncode({
            'authenticated': true,
            'plan': 'monthly',
            'phoneSuffix': '8969',
          }),
          200,
        );
      }
      return http.Response('{}', 404);
    });

    final api = MediNovaApi(client: client, storage: _MemoryStorage());
    addTearDown(api.close);
    Map<String, dynamic>? authedSession;

    await tester.pumpWidget(
      MaterialApp(
        home: SubscriptionAccessScreen(
          api: api,
          onAuthenticated: (s) => authedSession = s,
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Both options appear on the initial screen alongside the phone field.
    expect(find.text('Tk 5 / day'), findsOneWidget);
    expect(find.text('Tk 50 / 1 month'), findsOneWidget);

    await tester.enterText(
      find.widgetWithText(TextField, 'Banglalink mobile number'),
      '8801973808969',
    );
    await tester.ensureVisible(find.byType(CheckboxListTile));
    await tester.tap(find.byType(CheckboxListTile));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Subscribe (Tk 5/day)'));
    await tester.tap(find.text('Subscribe (Tk 5/day)'));
    await tester.pumpAndSettle();

    expect(find.text('Confirm subscription'), findsOneWidget);
    expect(find.text('Check subscription status'), findsOneWidget);

    await tester.ensureVisible(find.text('Check subscription status'));
    await tester.tap(find.text('Check subscription status'));
    await tester.pumpAndSettle();
    expect(authedSession?['authenticated'], isTrue);
    expect(authedSession?['plan'], 'daily');

    // Also verify switching to Tk 50 / 1 month CaaS flow.
    authedSession = null;
    await tester.pumpWidget(
      MaterialApp(
        key: const ValueKey('caas-flow'),
        home: SubscriptionAccessScreen(
          api: api,
          onAuthenticated: (s) => authedSession = s,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('Tk 50 / 1 month'));
    await tester.tap(find.text('Tk 50 / 1 month'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.widgetWithText(TextField, 'Banglalink mobile number'));
    await tester.enterText(
      find.widgetWithText(TextField, 'Banglalink mobile number'),
      '8801973808969',
    );
    await tester.ensureVisible(find.byType(CheckboxListTile));
    await tester.tap(find.byType(CheckboxListTile));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Send OTP (Tk 50)'));
    await tester.tap(find.text('Send OTP (Tk 50)'));
    await tester.pumpAndSettle();

    expect(find.text('Verify CaaS OTP'), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextField, 'Verification code'),
      '123456',
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Verify & unlock (Tk 50)'));
    await tester.tap(find.text('Verify & unlock (Tk 50)'));
    await tester.pumpAndSettle();

    expect(authedSession?['authenticated'], isTrue);
    expect(authedSession?['plan'], 'monthly');
    expect(recordedRequests.map((e) => e.$1).toList(), [
      'subscription/otp/request',
      'subscription/status',
      'subscription/otp/request',
      'subscription/otp/verify',
    ]);
  });
}

class _MemoryStorage extends FlutterSecureStorage {
  final Map<String, String> _values = {};

  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => _values[key];

  @override
  Future<void> write({
    required String key,
    required String? value,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (value == null) {
      _values.remove(key);
    } else {
      _values[key] = value;
    }
  }

  @override
  Future<void> delete({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => _values.remove(key);
}

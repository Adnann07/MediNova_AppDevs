import 'dart:async';
import 'dart:math' as math;

import 'package:audioplayers/audioplayers.dart';
import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:mediapipe_vision/mediapipe_vision.dart';

import 'cpr_coach_logic.dart';

/// Handles Bangla voice output using `flutter_tts` (`bn-BD`) when available
/// and falls back cleanly to bundled Bangla `.mp3` clips in `assets/cpr_audio/`.
class BanglaCprVoiceCoach {
  BanglaCprVoiceCoach({FlutterTts? tts, AudioPlayer? fallbackPlayer})
    : _tts = tts ?? FlutterTts(),
      _player = fallbackPlayer ?? AudioPlayer();

  final FlutterTts _tts;
  final AudioPlayer _player;

  bool _initialized = false;
  bool _banglaTtsAvailable = false;
  bool _muted = false;

  bool get banglaTtsAvailable => _banglaTtsAvailable;
  bool get isMuted => _muted;

  void setMuted(bool muted) {
    _muted = muted;
    if (muted) {
      unawaited(stopSpeech());
    }
  }

  /// Checks device TTS engines for working `bn-BD` / Bengali voice support.
  Future<void> initialize() async {
    if (_initialized) return;
    _initialized = true;
    try {
      final langResult = await _tts.isLanguageAvailable('bn-BD');
      var hasBangla = _isTruthyPlatformBool(langResult);
      if (!hasBangla) {
        final dynamic voices = await _tts.getVoices;
        if (voices is List) {
          for (final v in voices) {
            if (v is Map) {
              final locale = '${v['locale'] ?? v['name'] ?? ''}'.toLowerCase();
              if (locale.startsWith('bn')) {
                hasBangla = true;
                break;
              }
            }
          }
        }
      }
      if (hasBangla) {
        final dynamic setLang = await _tts.setLanguage('bn-BD');
        await _tts.setSpeechRate(0.5);
        await _tts.setVolume(1.0);
        await _tts.setPitch(1.0);
        _banglaTtsAvailable = setLang == null || _isTruthyPlatformBool(setLang);
      }
    } catch (_) {
      _banglaTtsAvailable = false;
    }
  }

  bool _isTruthyPlatformBool(dynamic value) {
    if (value is bool) return value;
    if (value is num) return value > 0;
    return value?.toString().toLowerCase() == 'true' || value?.toString() == '1';
  }

  /// Speaks the requested [CprVoicePrompt] in Bangla unless muted.
  Future<void> speak(CprVoicePrompt prompt) async {
    if (_muted) return;
    if (!_initialized) {
      await initialize();
    }

    if (_banglaTtsAvailable) {
      try {
        await _tts.stop();
        final dynamic res = await _tts.speak(prompt.banglaText);
        if (res == null || _isTruthyPlatformBool(res)) {
          return;
        }
      } catch (_) {
        // Fall through to bundled Bangla prerecorded audio.
      }
    }

    try {
      await _player.stop();
      await _player.play(AssetSource(prompt.assetPath));
    } catch (_) {
      // Ignore audio errors on headless/test devices cleanly.
    }
  }

  Future<void> stopSpeech() async {
    try {
      await _tts.stop();
    } catch (_) {}
    try {
      await _player.stop();
    } catch (_) {}
  }

  Future<void> dispose() async {
    await stopSpeech();
    try {
      await _player.dispose();
    } catch (_) {}
  }
}

enum _CoachSessionState { idle, running, paused, stopped }

/// Interactive on-device Bangla Voice-Based CPR Camera Coach.
class CprCoachScreen extends StatefulWidget {
  const CprCoachScreen({super.key, this.enableHardware = true});

  /// Allows tests to disable native camera / MediaPipe / TTS plugins safely.
  final bool enableHardware;

  @override
  State<CprCoachScreen> createState() => _CprCoachScreenState();
}

class _CprCoachScreenState extends State<CprCoachScreen>
    with WidgetsBindingObserver {
  final CprSignalProcessor _processor = CprSignalProcessor();
  final BanglaCprVoiceCoach _voice = BanglaCprVoiceCoach();

  CameraController? _cameraController;
  List<CameraDescription> _cameras = const [];
  int _selectedCameraIndex = 0;

  PoseLandmarker? _poseLandmarker;
  HandLandmarker? _handLandmarker;
  StreamSubscription<PoseLandmarkerResult>? _poseSub;
  StreamSubscription<HandLandmarkerResult>? _handSub;

  List<NormalizedLandmark> _latestPose = const [];
  List<List<NormalizedLandmark>> _latestHands = const [];

  bool _initializing = true;
  bool _streamActive = false;
  String? _setupError;

  _CoachSessionState _sessionState = _CoachSessionState.idle;
  CprFrameAssessment _assessment = CprFrameAssessment(
    compressionCount: 0,
    currentCpm: null,
    rateBand: CprRateBand.waiting,
    indicatorLevel: CprIndicatorLevel.neutral,
    handsTracked: false,
    armsStraight: null,
    shouldersAligned: null,
    statusMessageBangla: CprVoicePrompt.start.banglaText,
  );

  bool _voiceMuted = false;
  final Stopwatch _clock = Stopwatch();
  int _lastSentTimestampMs = -1;
  int _lastFrameProcessedEpochMs = 0;

  // Keeps the most recent pose result synced into hand/pose fused frames.
  int _latestPoseTimestampMs = -1;
  bool _isEvaluatingUi = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.enableHardware) {
      unawaited(_initializeCoach());
    } else {
      _initializing = false;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final controller = _cameraController;
    if (!widget.enableHardware || controller == null) return;
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused) {
      if (_sessionState == _CoachSessionState.running) {
        unawaited(_pauseSession(announce: false));
      }
      unawaited(_stopImageStream());
    } else if (state == AppLifecycleState.resumed &&
        controller.value.isInitialized &&
        _sessionState == _CoachSessionState.running) {
      unawaited(_startImageStream());
    }
  }

  Future<void> _initializeCoach() async {
    setState(() {
      _initializing = true;
      _setupError = null;
    });

    try {
      await _voice.initialize();

      // Load bundled MediaPipe Pose & Hand models cleanly (fallback to rootBundle bytes).
      final poseTask = await _createPoseLandmarker();
      final handTask = await _createHandLandmarker();
      _poseLandmarker = poseTask;
      _handLandmarker = handTask;

      _poseSub = poseTask.results.listen(_onPoseResult);
      _handSub = handTask.results.listen(_onHandResult);

      _cameras = await availableCameras();
      if (_cameras.isEmpty) {
        throw StateError('এই ডিভাইসে কোনো ক্যামেরা পাওয়া যায়নি।');
      }
      final backIdx = _cameras.indexWhere(
        (c) => c.lensDirection == CameraLensDirection.back,
      );
      _selectedCameraIndex = backIdx >= 0 ? backIdx : 0;
      await _initCameraController(_cameras[_selectedCameraIndex]);

      if (!mounted) return;
      setState(() => _initializing = false);
    } on CameraException catch (error) {
      if (!mounted) return;
      setState(() {
        _initializing = false;
        _setupError = error.code == 'CameraAccessDenied'
            ? 'ক্যামেরার অনুমতি প্রয়োজন। অনুগ্রহ করে অ্যাপ সেটিংস থেকে ক্যামেরা অনুমতি দিন।'
            : 'ক্যামেরা চালু করা যায়নি: ${error.description ?? error.code}';
      });
    } on MissingPluginException {
      if (!mounted) return;
      setState(() {
        _initializing = false;
        _setupError = 'এই প্ল্যাটফর্মে ক্যামেরা বা ভিশন প্লাগইন সক্রিয় নয়।';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _initializing = false;
        _setupError = 'মডেল বা ক্যামেরা প্রস্তুতিতে সমস্যা হয়েছে: $error';
      });
    }
  }

  Future<PoseLandmarker> _createPoseLandmarker() async {
    try {
      return await PoseLandmarker.create(
        PoseLandmarkerOptions(
          model: VisionModels.poseLandmarker,
          runningMode: RunningMode.liveStream,
          numPoses: 1,
          minPoseDetectionConfidence: 0.5,
          minPosePresenceConfidence: 0.5,
          minTrackingConfidence: 0.5,
        ),
      );
    } catch (_) {
      final bytes = await rootBundle.load(
        'assets/mediapipe/pose_landmarker_lite.task',
      );
      return PoseLandmarker.create(
        PoseLandmarkerOptions(
          modelBytes: bytes.buffer.asUint8List(
            bytes.offsetInBytes,
            bytes.lengthInBytes,
          ),
          runningMode: RunningMode.liveStream,
          numPoses: 1,
          minPoseDetectionConfidence: 0.5,
          minPosePresenceConfidence: 0.5,
          minTrackingConfidence: 0.5,
        ),
      );
    }
  }

  Future<HandLandmarker> _createHandLandmarker() async {
    try {
      return await HandLandmarker.create(
        HandLandmarkerOptions(
          model: VisionModels.handLandmarker,
          runningMode: RunningMode.liveStream,
          numHands: 2,
          minHandDetectionConfidence: 0.5,
          minHandPresenceConfidence: 0.5,
          minTrackingConfidence: 0.5,
        ),
      );
    } catch (_) {
      final bytes = await rootBundle.load(
        'assets/mediapipe/hand_landmarker.task',
      );
      return HandLandmarker.create(
        HandLandmarkerOptions(
          modelBytes: bytes.buffer.asUint8List(
            bytes.offsetInBytes,
            bytes.lengthInBytes,
          ),
          runningMode: RunningMode.liveStream,
          numHands: 2,
          minHandDetectionConfidence: 0.5,
          minHandPresenceConfidence: 0.5,
          minTrackingConfidence: 0.5,
        ),
      );
    }
  }

  Future<void> _initCameraController(CameraDescription description) async {
    final old = _cameraController;
    _cameraController = null;
    if (old != null) {
      if (old.value.isStreamingImages) {
        try {
          await old.stopImageStream();
        } catch (_) {}
      }
      await old.dispose();
    }

    final controller = CameraController(
      description,
      ResolutionPreset.medium,
      enableAudio: false,
      imageFormatGroup: defaultTargetPlatform == TargetPlatform.iOS
          ? ImageFormatGroup.bgra8888
          : ImageFormatGroup.yuv420,
    );
    await controller.initialize();
    _cameraController = controller;
  }

  Future<void> _switchCamera() async {
    if (_cameras.length < 2 || _initializing) return;
    final wasStreaming = _streamActive;
    await _stopImageStream();
    _selectedCameraIndex = (_selectedCameraIndex + 1) % _cameras.length;
    setState(() => _initializing = true);
    try {
      await _initCameraController(_cameras[_selectedCameraIndex]);
      if (wasStreaming && _sessionState == _CoachSessionState.running) {
        await _startImageStream();
      }
    } catch (error) {
      _setupError = 'ক্যামেরা পরিবর্তন করা যায়নি: $error';
    } finally {
      if (mounted) {
        setState(() => _initializing = false);
      }
    }
  }

  Future<void> _startSession() async {
    _processor.reset();
    _clock.reset();
    _clock.start();
    _lastSentTimestampMs = -1;
    _latestPose = const [];
    _latestHands = const [];
    setState(() {
      _sessionState = _CoachSessionState.running;
      _assessment = CprFrameAssessment(
        compressionCount: 0,
        currentCpm: null,
        rateBand: CprRateBand.waiting,
        indicatorLevel: CprIndicatorLevel.neutral,
        handsTracked: false,
        armsStraight: null,
        shouldersAligned: null,
        statusMessageBangla: CprVoicePrompt.start.banglaText,
      );
    });
    if (widget.enableHardware) {
      await _startImageStream();
      await _voice.speak(CprVoicePrompt.start);
    }
  }

  Future<void> _pauseSession({bool announce = true}) async {
    if (_sessionState != _CoachSessionState.running) return;
    _clock.stop();
    await _stopImageStream();
    if (!mounted) return;
    setState(() {
      _sessionState = _CoachSessionState.paused;
      _assessment = CprFrameAssessment(
        compressionCount: _assessment.compressionCount,
        currentCpm: _assessment.currentCpm,
        rateBand: _assessment.rateBand,
        indicatorLevel: _assessment.indicatorLevel,
        handsTracked: _assessment.handsTracked,
        armsStraight: _assessment.armsStraight,
        shouldersAligned: _assessment.shouldersAligned,
        statusMessageBangla: CprVoicePrompt.pause.banglaText,
      );
    });
    if (announce && widget.enableHardware) {
      await _voice.speak(CprVoicePrompt.pause);
    }
  }

  Future<void> _resumeSession() async {
    if (_sessionState != _CoachSessionState.paused) return;
    _clock.start();
    if (!mounted) return;
    setState(() {
      _sessionState = _CoachSessionState.running;
      _assessment = CprFrameAssessment(
        compressionCount: _assessment.compressionCount,
        currentCpm: _assessment.currentCpm,
        rateBand: _assessment.rateBand,
        indicatorLevel: _assessment.indicatorLevel,
        handsTracked: _assessment.handsTracked,
        armsStraight: _assessment.armsStraight,
        shouldersAligned: _assessment.shouldersAligned,
        statusMessageBangla: CprVoicePrompt.resume.banglaText,
      );
    });
    if (widget.enableHardware) {
      await _startImageStream();
      await _voice.speak(CprVoicePrompt.resume);
    }
  }

  Future<void> _stopSession() async {
    _clock.stop();
    await _stopImageStream();
    if (!mounted) return;
    setState(() {
      _sessionState = _CoachSessionState.stopped;
      _assessment = CprFrameAssessment(
        compressionCount: _assessment.compressionCount,
        currentCpm: _assessment.currentCpm,
        rateBand: _assessment.rateBand,
        indicatorLevel: _assessment.indicatorLevel,
        handsTracked: _assessment.handsTracked,
        armsStraight: _assessment.armsStraight,
        shouldersAligned: _assessment.shouldersAligned,
        statusMessageBangla: CprVoicePrompt.stop.banglaText,
      );
    });
    if (widget.enableHardware) {
      await _voice.speak(CprVoicePrompt.stop);
    }
  }

  Future<void> _startImageStream() async {
    final controller = _cameraController;
    if (controller == null || !controller.value.isInitialized || _streamActive) {
      return;
    }
    _streamActive = true;
    await controller.startImageStream(_onCameraImage);
  }

  Future<void> _stopImageStream() async {
    final controller = _cameraController;
    if (controller == null || !_streamActive) return;
    _streamActive = false;
    if (controller.value.isStreamingImages) {
      try {
        await controller.stopImageStream();
      } catch (_) {}
    }
  }

  void _onCameraImage(CameraImage cameraImage) {
    if (_sessionState != _CoachSessionState.running) return;
    final nowEpochMs = DateTime.now().millisecondsSinceEpoch;
    // Cap inference input around ~18 fps to keep frame conversions lightweight.
    if (nowEpochMs - _lastFrameProcessedEpochMs < 55) return;
    _lastFrameProcessedEpochMs = nowEpochMs;

    final visionImage = _cameraImageToVisionImage(cameraImage);
    if (visionImage == null) return;

    final controller = _cameraController;
    final rotation = controller?.description.sensorOrientation ?? 0;

    final elapsedMs = _clock.elapsedMilliseconds;
    _lastSentTimestampMs = elapsedMs > _lastSentTimestampMs
        ? elapsedMs
        : _lastSentTimestampMs + 1;
    final ts = _lastSentTimestampMs;

    try {
      _poseLandmarker?.detectAsync(
        visionImage,
        timestampMilliseconds: ts,
        rotationDegrees: rotation,
      );
      _handLandmarker?.detectAsync(
        visionImage,
        timestampMilliseconds: ts,
        rotationDegrees: rotation,
      );
    } catch (_) {
      // Drop frames cleanly if task is disposing.
    }
  }

  void _onPoseResult(PoseLandmarkerResult result) {
    if (!mounted || _sessionState != _CoachSessionState.running) return;
    _latestPose = result.poseLandmarks.isNotEmpty
        ? result.poseLandmarks.first
        : const [];
    _latestPoseTimestampMs = result.timestampMilliseconds ?? _clock.elapsedMilliseconds;
    _evaluateFrame(
      timestampMs: _latestPoseTimestampMs,
      pose: _latestPose,
      hands: _latestHands,
    );
  }

  void _onHandResult(HandLandmarkerResult result) {
    if (!mounted || _sessionState != _CoachSessionState.running) return;
    _latestHands = result.handLandmarks;
    final ts = result.timestampMilliseconds ?? _clock.elapsedMilliseconds;
    // Avoid double-stepping the signal within the exact same frame timestamp.
    if ((ts - _latestPoseTimestampMs).abs() <= 10) {
      if (mounted) setState(() {});
      return;
    }
    _evaluateFrame(timestampMs: ts, pose: _latestPose, hands: _latestHands);
  }

  void _evaluateFrame({
    required int timestampMs,
    required List<NormalizedLandmark> pose,
    required List<List<NormalizedLandmark>> hands,
  }) {
    if (_isEvaluatingUi) return;
    _isEvaluatingUi = true;
    try {
      final observation = _buildObservation(
        timestampMs: timestampMs,
        pose: pose,
        hands: hands,
      );
      final assessment = _processor.processFrame(observation);
      if (assessment.triggeredVoicePrompt case final prompt?) {
        unawaited(_voice.speak(prompt));
      }
      if (mounted) {
        setState(() => _assessment = assessment);
      }
    } finally {
      _isEvaluatingUi = false;
    }
  }

  CprFrameObservation _buildObservation({
    required int timestampMs,
    required List<NormalizedLandmark> pose,
    required List<List<NormalizedLandmark>> hands,
  }) {
    CprPoint? poseAt(int idx) {
      if (idx < 0 || idx >= pose.length) return null;
      final lm = pose[idx];
      return CprPoint(
        x: lm.x,
        y: lm.y,
        visibility: lm.visibility ?? lm.presence ?? 1.0,
      );
    }

    final handCenters = <CprPoint>[];
    for (final hand in hands) {
      if (hand.isEmpty) continue;
      // Palm center uses wrist + MCP knuckles (0, 5, 9, 13, 17) when present.
      const palmIndices = [0, 5, 9, 13, 17];
      double sx = 0;
      double sy = 0;
      var count = 0;
      for (final i in palmIndices) {
        if (i < hand.length) {
          sx += hand[i].x;
          sy += hand[i].y;
          count += 1;
        }
      }
      if (count > 0) {
        handCenters.add(CprPoint(x: sx / count, y: sy / count, visibility: 1.0));
      }
    }

    return CprFrameObservation(
      timestampMs: timestampMs,
      handCenters: handCenters,
      leftShoulder: poseAt(11),
      rightShoulder: poseAt(12),
      leftElbow: poseAt(13),
      rightElbow: poseAt(14),
      leftWrist: poseAt(15),
      rightWrist: poseAt(16),
    );
  }

  /// Converts CameraImage (BGRA8888 or YUV420 with stride-2 downsampling) to RGBA VisionImage.
  VisionImage? _cameraImageToVisionImage(CameraImage image) {
    final width = image.width;
    final height = image.height;
    if (width <= 0 || height <= 0 || image.planes.isEmpty) return null;

    if (image.format.group == ImageFormatGroup.bgra8888 &&
        image.planes.length == 1) {
      final plane = image.planes.first;
      return VisionImage.fromPixels(
        pixels: Uint8List.fromList(plane.bytes),
        width: width,
        height: height,
        format: VisionPixelFormat.bgra,
        bytesPerRow: plane.bytesPerRow,
      );
    }

    if (image.planes.length < 3) return null;

    // Downsample 2x on Android YUV420 to ~320x240 for responsive on-device inference.
    final step = width >= 480 ? 2 : 1;
    final outWidth = math.max(1, width ~/ step);
    final outHeight = math.max(1, height ~/ step);
    final rgba = Uint8List(outWidth * outHeight * 4);

    final yPlane = image.planes[0];
    final uPlane = image.planes[1];
    final vPlane = image.planes[2];
    final yRowStride = yPlane.bytesPerRow;
    final yPixelStride = yPlane.bytesPerPixel ?? 1;
    final uRowStride = uPlane.bytesPerRow;
    final uPixelStride = uPlane.bytesPerPixel ?? 1;
    final vRowStride = vPlane.bytesPerRow;
    final vPixelStride = vPlane.bytesPerPixel ?? 1;

    var outOffset = 0;
    for (var oy = 0; oy < outHeight; oy++) {
      final sy = oy * step;
      final yRow = sy * yRowStride;
      final uvY = sy >> 1;
      final uRow = uvY * uRowStride;
      final vRow = uvY * vRowStride;

      for (var ox = 0; ox < outWidth; ox++) {
        final sx = ox * step;
        final yIdx = yRow + sx * yPixelStride;
        final uvX = sx >> 1;
        final uIdx = uRow + uvX * uPixelStride;
        final vIdx = vRow + uvX * vPixelStride;

        if (yIdx >= yPlane.bytes.length ||
            uIdx >= uPlane.bytes.length ||
            vIdx >= vPlane.bytes.length) {
          rgba[outOffset++] = 0;
          rgba[outOffset++] = 0;
          rgba[outOffset++] = 0;
          rgba[outOffset++] = 255;
          continue;
        }

        final yp = yPlane.bytes[yIdx];
        final up = uPlane.bytes[uIdx] - 128;
        final vp = vPlane.bytes[vIdx] - 128;

        var r = (yp + ((1436 * vp) >> 10)).clamp(0, 255);
        var g = (yp - ((352 * up + 731 * vp) >> 10)).clamp(0, 255);
        var b = (yp + ((1814 * up) >> 10)).clamp(0, 255);

        rgba[outOffset++] = r;
        rgba[outOffset++] = g;
        rgba[outOffset++] = b;
        rgba[outOffset++] = 255;
      }
    }

    return VisionImage.fromPixels(
      pixels: rgba,
      width: outWidth,
      height: outHeight,
      format: VisionPixelFormat.rgba,
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_poseSub?.cancel());
    unawaited(_handSub?.cancel());
    unawaited(_cameraController?.dispose());
    unawaited(_poseLandmarker?.dispose());
    unawaited(_handLandmarker?.dispose());
    unawaited(_voice.dispose());
    super.dispose();
  }

  Color _indicatorColor(CprIndicatorLevel level) {
    switch (level) {
      case CprIndicatorLevel.green:
        return const Color(0xff138a4c);
      case CprIndicatorLevel.yellow:
        return const Color(0xffc97a00);
      case CprIndicatorLevel.red:
        return const Color(0xffc63637);
      case CprIndicatorLevel.neutral:
        return const Color(0xff087f78);
    }
  }

  String _rateLabelBangla(CprRateBand band) {
    switch (band) {
      case CprRateBand.waiting:
        return 'পরিমাপ অপেক্ষমাণ';
      case CprRateBand.tooSlow:
        return 'গতি ধীর';
      case CprRateBand.inRange:
        return 'সঠিক গতি';
      case CprRateBand.tooFast:
        return 'গতি বেশি';
    }
  }

  @override
  Widget build(BuildContext context) {
    final indicatorColor = _indicatorColor(_assessment.indicatorLevel);
    final cpmDisplay = _assessment.currentCpm == null
        ? '--'
        : _assessment.currentCpm!.round().toString();

    return Scaffold(
      backgroundColor: const Color(0xfff4f7f7),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
        children: [
          _buildHeaderCard(),
          const SizedBox(height: 12),
          _buildCameraViewport(indicatorColor),
          const SizedBox(height: 12),
          _buildBanglaFeedbackBanner(indicatorColor),
          const SizedBox(height: 12),
          _buildMetricsRow(cpmDisplay, indicatorColor),
          const SizedBox(height: 12),
          _buildControlsCard(),
          const SizedBox(height: 12),
          _buildGuidelinesAndSafetyCard(),
        ],
      ),
    );
  }

  Widget _buildHeaderCard() {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'বাংলা সিপিআর কোচ (CPR Coach)',
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                  color: Color(0xff173b3a),
                ),
              ),
              SizedBox(height: 4),
              Text(
                'অন-ডিভাইস ক্যামেরা ও বাংলা ভয়েস নির্দেশনা সহ প্রাপ্তবয়স্কদের সিপিআর অনুশীলন।',
                style: TextStyle(fontSize: 13, color: Color(0xff4c6665)),
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        IconButton.filledTonal(
          tooltip: _voiceMuted ? 'ভয়েস চালু করুন' : 'ভয়েস মিউট করুন',
          onPressed: () {
            final next = !_voiceMuted;
            setState(() => _voiceMuted = next);
            _voice.setMuted(next);
          },
          icon: Icon(
            _voiceMuted ? Icons.volume_off_rounded : Icons.volume_up_rounded,
          ),
        ),
      ],
    );
  }

  Widget _buildCameraViewport(Color indicatorColor) {
    final controller = _cameraController;
    final isFrontCamera =
        _cameras.isNotEmpty &&
        _selectedCameraIndex < _cameras.length &&
        _cameras[_selectedCameraIndex].lensDirection ==
            CameraLensDirection.front;

    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      color: const Color(0xff0f2020),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: AspectRatio(
        aspectRatio: controller != null && controller.value.isInitialized
            ? (1 / controller.value.aspectRatio).clamp(0.65, 1.35)
            : 4 / 3,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (_initializing)
              const Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    CircularProgressIndicator(color: Colors.white),
                    SizedBox(height: 10),
                    Text(
                      'ক্যামেরা ও ল্যান্ডমার্ক মডেল প্রস্তুত হচ্ছে...',
                      style: TextStyle(color: Colors.white70, fontSize: 13),
                    ),
                  ],
                ),
              )
            else if (_setupError != null)
              Center(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.videocam_off_outlined,
                        color: Colors.white70,
                        size: 40,
                      ),
                      const SizedBox(height: 10),
                      Text(
                        _setupError!,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 13.5,
                        ),
                      ),
                      const SizedBox(height: 12),
                      FilledButton.icon(
                        onPressed: _initializeCoach,
                        icon: const Icon(Icons.refresh_rounded),
                        label: const Text('আবার চেষ্টা করুন'),
                      ),
                    ],
                  ),
                ),
              )
            else if (controller != null && controller.value.isInitialized)
              CameraPreview(controller)
            else
              const Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.videocam_outlined,
                      color: Colors.white54,
                      size: 42,
                    ),
                    SizedBox(height: 8),
                    Text(
                      'লাইভ ক্যামেরা প্রিভিউ প্রস্তুত',
                      style: TextStyle(color: Colors.white70, fontSize: 13),
                    ),
                  ],
                ),
              ),
            if (!_initializing && _setupError == null)
              CustomPaint(
                painter: _CprLandmarkPainter(
                  pose: _latestPose,
                  hands: _latestHands,
                  mirrorX: isFrontCamera,
                  indicatorColor: indicatorColor,
                ),
              ),
            Positioned(
              top: 10,
              left: 10,
              right: 10,
              child: Row(
                children: [
                  _OverlayBadge(
                    color: indicatorColor,
                    label: _assessment.handsTracked
                        ? 'হাত শনাক্ত হয়েছে'
                        : 'হাত খুঁজছে',
                  ),
                  const SizedBox(width: 8),
                  _OverlayBadge(
                    color: Colors.black87,
                    label: _voiceMuted
                        ? 'ভয়েস মিউট'
                        : (_voice.banglaTtsAvailable
                            ? 'বাংলা TTS সক্রিয়'
                            : 'বাংলা অডিও ফ্যালব্যাক'),
                  ),
                  const Spacer(),
                  if (_cameras.length > 1)
                    Material(
                      color: Colors.black54,
                      shape: const CircleBorder(),
                      child: IconButton(
                        tooltip: 'ক্যামেরা পরিবর্তন',
                        onPressed: _switchCamera,
                        icon: const Icon(
                          Icons.cameraswitch_rounded,
                          color: Colors.white,
                          size: 20,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBanglaFeedbackBanner(Color indicatorColor) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: indicatorColor.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: indicatorColor.withValues(alpha: 0.45)),
      ),
      child: Row(
        children: [
          Container(
            width: 12,
            height: 12,
            decoration: BoxDecoration(
              color: indicatorColor,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              _assessment.statusMessageBangla,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: indicatorColor,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMetricsRow(String cpmDisplay, Color indicatorColor) {
    return Row(
      children: [
        Expanded(
          child: _MetricTile(
            label: 'চাপ সংখ্যা',
            value: '${_assessment.compressionCount}',
            sublabel: 'অনুপাত $kCprCompressionBreathRatio',
            accent: const Color(0xff173b3a),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _MetricTile(
            label: 'বর্তমান গতি (CPM)',
            value: cpmDisplay,
            sublabel: _rateLabelBangla(_assessment.rateBand),
            accent: indicatorColor,
          ),
        ),
        const SizedBox(width: 8),
        const Expanded(
          child: _MetricTile(
            label: 'লক্ষ্য মাত্রা',
            value: '100–120',
            sublabel: 'প্রতি মিনিটে চাপ',
            accent: Color(0xff087f78),
          ),
        ),
      ],
    );
  }

  Widget _buildControlsCard() {
    final running = _sessionState == _CoachSessionState.running;
    final paused = _sessionState == _CoachSessionState.paused;

    return Card(
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: _initializing
                        ? null
                        : running
                        ? null
                        : paused
                        ? _resumeSession
                        : _startSession,
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xff087f78),
                    ),
                    icon: const Icon(Icons.play_arrow_rounded),
                    label: Text(paused ? 'আবার শুরু' : 'শুরু করুন'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: running ? _pauseSession : null,
                    icon: const Icon(Icons.pause_rounded),
                    label: const Text('বিরতি'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: (running || paused) ? _stopSession : null,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: const Color(0xffb42318),
                    ),
                    icon: const Icon(Icons.stop_rounded),
                    label: const Text('থামান'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                _PostureChip(
                  label: 'হাত সোজা',
                  state: _assessment.armsStraight,
                ),
                _PostureChip(
                  label: 'কাঁধ বুকের উপরে',
                  state: _assessment.shouldersAligned,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildGuidelinesAndSafetyCard() {
    return Card(
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Adult 2025 CPR Guidelines & Transparency',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: Color(0xff173b3a),
              ),
            ),
            const SizedBox(height: 8),
            const _TargetBullet(
              title: 'Compression rate: 100–120 CPM',
              detail: 'Estimated via rolling average cycle intervals (Camera-tracked).',
            ),
            const _TargetBullet(
              title: 'Compression depth: $kCprTargetDepthText',
              detail: 'Training target only — not camera-verified on a monocular camera.',
            ),
            const _TargetBullet(
              title: 'Chest recoil: Full recoil after each compression',
              detail: 'Training target only — not camera-verified on a monocular camera.',
            ),
            const _TargetBullet(
              title: 'Form & ratio: Straight arms, shoulders over chest, $kCprCompressionBreathRatio',
              detail: 'Arms/shoulders checked only when clearly visible; $kCprCompressionBreathRatio when giving breaths.',
            ),
            const Divider(height: 18),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: const Color(0xfffff7e6),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xfff5d08a)),
              ),
              child: const Text(
                'Adult CPR practice & training aid only (do not apply adult depth/rate targets to infants or children). '
                'All camera frames stay strictly on-device and are never uploaded. '
                'This feature is not clinically validated and does not replace certified CPR training or emergency services.',
                style: TextStyle(fontSize: 12, color: Color(0xff5c4100), height: 1.35),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _OverlayBadge extends StatelessWidget {
  const _OverlayBadge({required this.color, required this.label});

  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.85),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 11.5,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _MetricTile extends StatelessWidget {
  const _MetricTile({
    required this.label,
    required this.value,
    required this.sublabel,
    required this.accent,
  });

  final String label;
  final String value;
  final String sublabel;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
        child: Column(
          children: [
            Text(
              label,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 11.5, color: Color(0xff4c6665)),
            ),
            const SizedBox(height: 4),
            Text(
              value,
              style: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w800,
                color: accent,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              sublabel,
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 11, color: Color(0xff5b7170)),
            ),
          ],
        ),
      ),
    );
  }
}

class _PostureChip extends StatelessWidget {
  const _PostureChip({required this.label, required this.state});

  final String label;
  final bool? state;

  @override
  Widget build(BuildContext context) {
    final (Color bg, Color fg, String status) = switch (state) {
      true => (const Color(0xffe6f6ee), const Color(0xff138a4c), 'ঠিক আছে'),
      false => (const Color(0xfffdecea), const Color(0xffc63637), 'ঠিক করুন'),
      null => (const Color(0xffeef2f2), const Color(0xff526766), 'অদৃশ্য'),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        '$label: $status',
        style: TextStyle(color: fg, fontSize: 12, fontWeight: FontWeight.w600),
      ),
    );
  }
}

class _TargetBullet extends StatelessWidget {
  const _TargetBullet({required this.title, required this.detail});

  final String title;
  final String detail;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: Color(0xff173b3a),
            ),
          ),
          Text(
            detail,
            style: const TextStyle(fontSize: 11.5, color: Color(0xff526766)),
          ),
        ],
      ),
    );
  }
}

class _CprLandmarkPainter extends CustomPainter {
  const _CprLandmarkPainter({
    required this.pose,
    required this.hands,
    required this.mirrorX,
    required this.indicatorColor,
  });

  final List<NormalizedLandmark> pose;
  final List<List<NormalizedLandmark>> hands;
  final bool mirrorX;
  final Color indicatorColor;

  static const _upperBodyEdges = [
    (11, 12),
    (11, 13),
    (13, 15),
    (12, 14),
    (14, 16),
    (11, 23),
    (12, 24),
    (23, 24),
  ];

  Offset _toCanvas(NormalizedLandmark lm, Size size) {
    final nx = mirrorX ? (1.0 - lm.x) : lm.x;
    return Offset(nx * size.width, lm.y * size.height);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final poseEdgePaint = Paint()
      ..color = Colors.white70
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.round;

    final poseJointPaint = Paint()
      ..color = indicatorColor
      ..style = PaintingStyle.fill;

    for (final (a, b) in _upperBodyEdges) {
      if (a >= pose.length || b >= pose.length) continue;
      final pa = pose[a];
      final pb = pose[b];
      if ((pa.visibility ?? 1.0) < 0.45 || (pb.visibility ?? 1.0) < 0.45) {
        continue;
      }
      canvas.drawLine(_toCanvas(pa, size), _toCanvas(pb, size), poseEdgePaint);
    }

    for (final idx in const [11, 12, 13, 14, 15, 16]) {
      if (idx >= pose.length) continue;
      final lm = pose[idx];
      if ((lm.visibility ?? 1.0) < 0.45) continue;
      canvas.drawCircle(_toCanvas(lm, size), 5, poseJointPaint);
    }

    final handEdgePaint = Paint()
      ..color = const Color(0xff38d9a9)
      ..strokeWidth = 2.0
      ..strokeCap = StrokeCap.round;
    final handJointPaint = Paint()
      ..color = const Color(0xff00e5ff)
      ..style = PaintingStyle.fill;

    for (final hand in hands) {
      for (final (a, b) in HandLandmarksConnections.all) {
        if (a < hand.length && b < hand.length) {
          canvas.drawLine(
            _toCanvas(hand[a], size),
            _toCanvas(hand[b], size),
            handEdgePaint,
          );
        }
      }
      for (final lm in hand) {
        canvas.drawCircle(_toCanvas(lm, size), 3, handJointPaint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _CprLandmarkPainter oldDelegate) {
    return oldDelegate.pose != pose ||
        oldDelegate.hands != hands ||
        oldDelegate.mirrorX != mirrorX ||
        oldDelegate.indicatorColor != indicatorColor;
  }
}

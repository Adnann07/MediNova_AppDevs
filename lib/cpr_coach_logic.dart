import 'dart:collection';
import 'dart:math' as math;

/// Target adult CPR cadence bounds (2025 AHA & ERC Basic Life Support guidelines).
const double kCprTargetMinCpm = 100.0;
const double kCprTargetMaxCpm = 120.0;
const String kCprTargetDepthText = '5–6 cm';
const String kCprCompressionBreathRatio = '30:2';

/// Exact spoken and displayed Bangla coaching prompts mandated for CPR coaching.
enum CprVoicePrompt {
  start(
    id: 'start',
    banglaText: 'সিপিআর অনুশীলন শুরু করুন।',
    assetPath: 'cpr_audio/start.mp3',
    isCorrective: false,
  ),
  correctRate(
    id: 'correct_rate',
    banglaText: 'খুব ভালো! এই গতিতে চালিয়ে যান।',
    assetPath: 'cpr_audio/correct_rate.mp3',
    isCorrective: false,
  ),
  tooSlow(
    id: 'too_slow',
    banglaText: 'আপনার চাপ দেওয়ার গতি একটু বাড়ান।',
    assetPath: 'cpr_audio/too_slow.mp3',
    isCorrective: true,
  ),
  tooFast(
    id: 'too_fast',
    banglaText: 'একটু ধীরে চাপ দিন।',
    assetPath: 'cpr_audio/too_fast.mp3',
    isCorrective: true,
  ),
  straightenArms(
    id: 'straighten_arms',
    banglaText: 'আপনার দুই হাত সোজা রাখুন।',
    assetPath: 'cpr_audio/straighten_arms.mp3',
    isCorrective: true,
  ),
  shoulderPosition(
    id: 'shoulder_position',
    banglaText: 'আপনার কাঁধ বুকের ঠিক উপরে রাখুন।',
    assetPath: 'cpr_audio/shoulder_position.mp3',
    isCorrective: true,
  ),
  poorTracking(
    id: 'poor_tracking',
    banglaText: 'আপনার হাত ক্যামেরায় স্পষ্ট দেখা যাচ্ছে না। অবস্থান ঠিক করুন।',
    assetPath: 'cpr_audio/poor_tracking.mp3',
    isCorrective: true,
  ),
  pause(
    id: 'pause',
    banglaText: 'অনুশীলন সাময়িকভাবে বন্ধ হয়েছে।',
    assetPath: 'cpr_audio/pause.mp3',
    isCorrective: false,
  ),
  resume(
    id: 'resume',
    banglaText: 'আবার শুরু করুন।',
    assetPath: 'cpr_audio/resume.mp3',
    isCorrective: false,
  ),
  stop(
    id: 'stop',
    banglaText: 'অনুশীলন শেষ হয়েছে।',
    assetPath: 'cpr_audio/stop.mp3',
    isCorrective: false,
  );

  const CprVoicePrompt({
    required this.id,
    required this.banglaText,
    required this.assetPath,
    required this.isCorrective,
  });

  final String id;
  final String banglaText;
  final String assetPath;
  final bool isCorrective;
}

/// Normalized 2D landmark point (x, y in [0, 1] relative to display frame).
class CprPoint {
  const CprPoint({required this.x, required this.y, this.visibility = 1.0});

  final double x;
  final double y;
  final double visibility;
}

/// Extracted landmarks for one camera frame (display-oriented normalized coords).
class CprFrameObservation {
  const CprFrameObservation({
    required this.timestampMs,
    this.handCenters = const [],
    this.leftShoulder,
    this.rightShoulder,
    this.leftElbow,
    this.rightElbow,
    this.leftWrist,
    this.rightWrist,
  });

  final int timestampMs;

  /// Centers of detected hands from MediaPipe Hand Landmarker.
  final List<CprPoint> handCenters;

  final CprPoint? leftShoulder;
  final CprPoint? rightShoulder;
  final CprPoint? leftElbow;
  final CprPoint? rightElbow;
  final CprPoint? leftWrist;
  final CprPoint? rightWrist;
}

enum CprRateBand { waiting, tooSlow, inRange, tooFast }

enum CprIndicatorLevel { neutral, green, yellow, red }

/// Evaluated metrics and feedback produced for a single processed frame.
class CprFrameAssessment {
  const CprFrameAssessment({
    required this.compressionCount,
    required this.currentCpm,
    required this.rateBand,
    required this.indicatorLevel,
    required this.handsTracked,
    required this.armsStraight,
    required this.shouldersAligned,
    required this.statusMessageBangla,
    this.triggeredVoicePrompt,
  });

  final int compressionCount;
  final double? currentCpm;
  final CprRateBand rateBand;
  final CprIndicatorLevel indicatorLevel;
  final bool handsTracked;

  /// Null when elbows/shoulders are not clearly visible.
  final bool? armsStraight;

  /// Null when shoulders or hand compression point are not clearly visible.
  final bool? shouldersAligned;

  final String statusMessageBangla;
  final CprVoicePrompt? triggeredVoicePrompt;
}

/// Pure-Dart VISIOCPR signal processor and coaching decision engine.
///
/// Follows Li & Lu (2026) VISIOCPR methodology:
/// 1. Extracts vertical position of the compression hand point.
/// 2. Smooths the displacement signal (median-of-3 outlier filter + weighted smoothing).
/// 3. Detects compression cycles via valley-to-peak transitions with amplitude and
///    refractory gating to reject micro-movements and duplicate counts.
/// 4. Computes rolling CPM = 60 / average interval (seconds).
/// 5. Evaluates arm straightness and shoulder alignment only when landmarks are clearly visible.
/// 6. Prioritizes persistent issues and enforces >= 10s cooldown between repeated voice corrections.
class CprSignalProcessor {
  CprSignalProcessor({
    this.minVisibility = 0.5,
    this.minAmplitudeNormalized = 0.025,
    this.minPeakIntervalMs = 260,
    this.maxStaleGapMs = 2500,
    this.rollingWindowSize = 6,
    this.persistenceMs = 1200,
    this.repeatCorrectionCooldownMs = 10000,
    this.minGlobalSpeechGapMs = 5000,
    this.correctPraiseCooldownMs = 15000,
  });

  final double minVisibility;
  final double minAmplitudeNormalized;
  final int minPeakIntervalMs;
  final int maxStaleGapMs;
  final int rollingWindowSize;
  final int persistenceMs;
  final int repeatCorrectionCooldownMs;
  final int minGlobalSpeechGapMs;
  final int correctPraiseCooldownMs;

  int _compressionCount = 0;
  final ListQueue<double> _recentIntervalsSec = ListQueue<double>();
  int? _lastPeakTimestampMs;

  // Signal smoothing buffers
  final ListQueue<double> _rawYWindow = ListQueue<double>();
  double? _emaY;

  // Valley / peak cycle state machine
  bool _seekingPeak = true;
  double? _currentValleyY;
  double? _candidatePeakY;
  int? _candidatePeakTimeMs;

  // Issue persistence & voice prompt cooldown state
  final Map<CprVoicePrompt, int> _issueStartMs = {};
  final Map<CprVoicePrompt, int> _lastSpokenMs = {};
  int? _lastAnySpeechMs;
  int? _goodRateStartMs;

  int get compressionCount => _compressionCount;

  /// Clears runtime cycle and cooldown state when starting a new session.
  void reset() {
    _compressionCount = 0;
    _recentIntervalsSec.clear();
    _lastPeakTimestampMs = null;
    _rawYWindow.clear();
    _emaY = null;
    _seekingPeak = true;
    _currentValleyY = null;
    _candidatePeakY = null;
    _candidatePeakTimeMs = null;
    _issueStartMs.clear();
    _lastSpokenMs.clear();
    _lastAnySpeechMs = null;
    _goodRateStartMs = null;
  }

  /// Processes one landmark observation frame and returns CPR coaching assessment.
  CprFrameAssessment processFrame(CprFrameObservation frame) {
    final compressionPoint = _resolveCompressionPoint(frame);
    final handsTracked = compressionPoint != null;

    if (compressionPoint != null) {
      _ingestCompressionY(
        y: compressionPoint.y,
        timestampMs: frame.timestampMs,
        dynamicMinAmplitude: _computeDynamicAmplitude(frame),
      );
    } else {
      // Break peak-valley tracking cleanly during occluded intervals without clearing count.
      _candidatePeakY = null;
      _candidatePeakTimeMs = null;
    }

    // Expire rolling CPM if no compression happened recently.
    if (_lastPeakTimestampMs != null &&
        frame.timestampMs - _lastPeakTimestampMs! > maxStaleGapMs) {
      _recentIntervalsSec.clear();
    }

    final currentCpm = _computeCurrentCpm();
    final rateBand = _classifyRate(currentCpm);

    final bool? armsStraight = _evaluateArmStraightness(frame);
    final bool? shouldersAligned = _evaluateShoulderAlignment(
      frame,
      compressionPoint,
    );

    final poorTrackingActive = !handsTracked;
    final tooSlowActive = rateBand == CprRateBand.tooSlow;
    final tooFastActive = rateBand == CprRateBand.tooFast;
    final bendArmsActive = handsTracked && armsStraight == false;
    final shoulderOffActive = handsTracked && shouldersAligned == false;
    final inRangeActive =
        handsTracked &&
        rateBand == CprRateBand.inRange &&
        armsStraight != false &&
        shouldersAligned != false;

    _updatePersistence(
      CprVoicePrompt.poorTracking,
      poorTrackingActive,
      frame.timestampMs,
    );
    _updatePersistence(
      CprVoicePrompt.tooSlow,
      tooSlowActive,
      frame.timestampMs,
    );
    _updatePersistence(
      CprVoicePrompt.tooFast,
      tooFastActive,
      frame.timestampMs,
    );
    _updatePersistence(
      CprVoicePrompt.straightenArms,
      bendArmsActive,
      frame.timestampMs,
    );
    _updatePersistence(
      CprVoicePrompt.shoulderPosition,
      shoulderOffActive,
      frame.timestampMs,
    );

    if (inRangeActive) {
      _goodRateStartMs ??= frame.timestampMs;
    } else {
      _goodRateStartMs = null;
    }

    final indicatorLevel = _computeIndicatorLevel(
      handsTracked: handsTracked,
      rateBand: rateBand,
      currentCpm: currentCpm,
      armsStraight: armsStraight,
      shouldersAligned: shouldersAligned,
    );

    final statusMessage = _pickDisplayStatusBangla(
      handsTracked: handsTracked,
      rateBand: rateBand,
      armsStraight: armsStraight,
      shouldersAligned: shouldersAligned,
    );

    final triggeredPrompt = _selectVoicePrompt(
      timestampMs: frame.timestampMs,
      poorTracking: poorTrackingActive,
      tooSlow: tooSlowActive,
      tooFast: tooFastActive,
      bendArms: bendArmsActive,
      shoulderOff: shoulderOffActive,
      inRange: inRangeActive,
    );

    return CprFrameAssessment(
      compressionCount: _compressionCount,
      currentCpm: currentCpm,
      rateBand: rateBand,
      indicatorLevel: indicatorLevel,
      handsTracked: handsTracked,
      armsStraight: armsStraight,
      shouldersAligned: shouldersAligned,
      statusMessageBangla: statusMessage,
      triggeredVoicePrompt: triggeredPrompt,
    );
  }

  /// Resolves the compression hand center; prefers Hand Landmarker, falls back
  /// to visible pose wrists only if both wrists are clearly tracked near each other.
  CprPoint? _resolveCompressionPoint(CprFrameObservation frame) {
    final validHands = frame.handCenters
        .where((p) => p.visibility >= minVisibility)
        .toList();
    if (validHands.isNotEmpty) {
      double sx = 0;
      double sy = 0;
      for (final h in validHands) {
        sx += h.x;
        sy += h.y;
      }
      return CprPoint(
        x: sx / validHands.length,
        y: sy / validHands.length,
        visibility: 1.0,
      );
    }

    final lw = frame.leftWrist;
    final rw = frame.rightWrist;
    if (lw != null &&
        rw != null &&
        lw.visibility >= 0.6 &&
        rw.visibility >= 0.6) {
      return CprPoint(
        x: (lw.x + rw.x) / 2,
        y: (lw.y + rw.y) / 2,
        visibility: math.min(lw.visibility, rw.visibility),
      );
    }
    return null;
  }

  double _computeDynamicAmplitude(CprFrameObservation frame) {
    final ls = frame.leftShoulder;
    final rs = frame.rightShoulder;
    if (_isVisible(ls) && _isVisible(rs)) {
      final shoulderSpan = _distance(ls!, rs!);
      return math.max(minAmplitudeNormalized, shoulderSpan * 0.08);
    }
    return minAmplitudeNormalized;
  }

  void _ingestCompressionY({
    required double y,
    required int timestampMs,
    required double dynamicMinAmplitude,
  }) {
    // Stage 1: median-of-3 suppresses single-frame tracking spikes.
    _rawYWindow.addLast(y);
    while (_rawYWindow.length > 3) {
      _rawYWindow.removeFirst();
    }
    final sorted = _rawYWindow.toList()..sort();
    final medianY = sorted[sorted.length ~/ 2];

    // Stage 2: low-pass exponential smoothing keeps 1.6-2.5 Hz CPR motion clean.
    const alpha = 0.55;
    _emaY = _emaY == null ? medianY : (alpha * medianY + (1 - alpha) * _emaY!);
    final smoothedY = _emaY!;

    if (_currentValleyY == null) {
      _currentValleyY = smoothedY;
      _candidatePeakY = smoothedY;
      _candidatePeakTimeMs = timestampMs;
      _seekingPeak = true;
      return;
    }

    if (_seekingPeak) {
      if (smoothedY < _currentValleyY!) {
        // Still moving upward toward top of chest recoil before compression downstroke.
        _currentValleyY = smoothedY;
        _candidatePeakY = smoothedY;
        _candidatePeakTimeMs = timestampMs;
      } else if (smoothedY >= (_candidatePeakY ?? smoothedY)) {
        // Downstroke continues (y increases downward in image coordinates).
        _candidatePeakY = smoothedY;
        _candidatePeakTimeMs = timestampMs;
      } else {
        // Reversal upward detected after a downstroke peak: validate amplitude + recoil threshold.
        final strokeAmplitude = (_candidatePeakY! - _currentValleyY!);
        final recoilAmount = _candidatePeakY! - smoothedY;
        if (strokeAmplitude >= dynamicMinAmplitude &&
            recoilAmount >= strokeAmplitude * 0.35) {
          _registerCompressionPeak(_candidatePeakTimeMs ?? timestampMs);
          _seekingPeak = false;
          _currentValleyY = smoothedY;
        }
      }
    } else {
      // Returning upward to top recoil valley before arming next compression downstroke.
      if (smoothedY <= _currentValleyY!) {
        _currentValleyY = smoothedY;
      } else {
        final riseFromValley = smoothedY - _currentValleyY!;
        if (riseFromValley >= dynamicMinAmplitude * 0.35) {
          _seekingPeak = true;
          _candidatePeakY = smoothedY;
          _candidatePeakTimeMs = timestampMs;
        }
      }
    }
  }

  void _registerCompressionPeak(int peakTimeMs) {
    if (_lastPeakTimestampMs != null) {
      final deltaMs = peakTimeMs - _lastPeakTimestampMs!;
      if (deltaMs < minPeakIntervalMs) {
        // Reject duplicate double-bounce within refractory window.
        return;
      }
      if (deltaMs <= maxStaleGapMs) {
        _recentIntervalsSec.addLast(deltaMs / 1000.0);
        while (_recentIntervalsSec.length > rollingWindowSize) {
          _recentIntervalsSec.removeFirst();
        }
      } else {
        _recentIntervalsSec.clear();
      }
    }
    _lastPeakTimestampMs = peakTimeMs;
    _compressionCount += 1;
  }

  double? _computeCurrentCpm() {
    if (_recentIntervalsSec.isEmpty) return null;
    double sumSec = 0;
    for (final dt in _recentIntervalsSec) {
      sumSec += dt;
    }
    final avgIntervalSec = sumSec / _recentIntervalsSec.length;
    if (avgIntervalSec <= 0) return null;
    return 60.0 / avgIntervalSec;
  }

  CprRateBand _classifyRate(double? cpm) {
    if (cpm == null) return CprRateBand.waiting;
    if (cpm < kCprTargetMinCpm) return CprRateBand.tooSlow;
    if (cpm > kCprTargetMaxCpm) return CprRateBand.tooFast;
    return CprRateBand.inRange;
  }

  bool? _evaluateArmStraightness(CprFrameObservation frame) {
    final angles = <double>[];
    if (_isVisible(frame.leftShoulder) &&
        _isVisible(frame.leftElbow) &&
        _isVisible(frame.leftWrist)) {
      angles.add(
        _jointAngleDegrees(
          frame.leftShoulder!,
          frame.leftElbow!,
          frame.leftWrist!,
        ),
      );
    }
    if (_isVisible(frame.rightShoulder) &&
        _isVisible(frame.rightElbow) &&
        _isVisible(frame.rightWrist)) {
      angles.add(
        _jointAngleDegrees(
          frame.rightShoulder!,
          frame.rightElbow!,
          frame.rightWrist!,
        ),
      );
    }
    if (angles.isEmpty) return null;
    final avgAngle = angles.reduce((a, b) => a + b) / angles.length;
    return avgAngle >= 155.0;
  }

  bool? _evaluateShoulderAlignment(
    CprFrameObservation frame,
    CprPoint? handPoint,
  ) {
    if (handPoint == null) return null;
    final ls = frame.leftShoulder;
    final rs = frame.rightShoulder;
    final hasLeft = _isVisible(ls);
    final hasRight = _isVisible(rs);
    if (!hasLeft && !hasRight) return null;

    final double shoulderMidX;
    final double shoulderMidY;
    final double toleranceX;
    if (hasLeft && hasRight) {
      shoulderMidX = (ls!.x + rs!.x) / 2;
      shoulderMidY = (ls.y + rs.y) / 2;
      final shoulderSpan = _distance(ls, rs);
      toleranceX = math.max(0.09, shoulderSpan * 0.65);
    } else {
      final only = hasLeft ? ls! : rs!;
      shoulderMidX = only.x;
      shoulderMidY = only.y;
      toleranceX = 0.14;
    }

    // Shoulders must stay vertically above the hands (smaller image y) and centered horizontally.
    final aboveHands = shoulderMidY < handPoint.y;
    final horizontallyAligned = (shoulderMidX - handPoint.x).abs() <= toleranceX;
    return aboveHands && horizontallyAligned;
  }

  bool _isVisible(CprPoint? p) => p != null && p.visibility >= minVisibility;

  double _distance(CprPoint a, CprPoint b) {
    final dx = a.x - b.x;
    final dy = a.y - b.y;
    return math.sqrt(dx * dx + dy * dy);
  }

  double _jointAngleDegrees(CprPoint a, CprPoint b, CprPoint c) {
    final bax = a.x - b.x;
    final bay = a.y - b.y;
    final bcx = c.x - b.x;
    final bcy = c.y - b.y;
    final magBa = math.sqrt(bax * bax + bay * bay);
    final magBc = math.sqrt(bcx * bcx + bcy * bcy);
    if (magBa < 1e-6 || magBc < 1e-6) return 180.0;
    final cosTheta = ((bax * bcx + bay * bcy) / (magBa * magBc)).clamp(-1.0, 1.0);
    return math.acos(cosTheta) * (180.0 / math.pi);
  }

  void _updatePersistence(
    CprVoicePrompt prompt,
    bool active,
    int timestampMs,
  ) {
    if (active) {
      _issueStartMs[prompt] ??= timestampMs;
    } else {
      _issueStartMs.remove(prompt);
    }
  }

  CprIndicatorLevel _computeIndicatorLevel({
    required bool handsTracked,
    required CprRateBand rateBand,
    required double? currentCpm,
    required bool? armsStraight,
    required bool? shouldersAligned,
  }) {
    if (!handsTracked) return CprIndicatorLevel.red;
    if (rateBand == CprRateBand.waiting || currentCpm == null) {
      return CprIndicatorLevel.neutral;
    }
    if (currentCpm < 90 || currentCpm > 135) {
      return CprIndicatorLevel.red;
    }
    if (rateBand == CprRateBand.inRange &&
        armsStraight != false &&
        shouldersAligned != false) {
      return CprIndicatorLevel.green;
    }
    return CprIndicatorLevel.yellow;
  }

  String _pickDisplayStatusBangla({
    required bool handsTracked,
    required CprRateBand rateBand,
    required bool? armsStraight,
    required bool? shouldersAligned,
  }) {
    if (!handsTracked) return CprVoicePrompt.poorTracking.banglaText;
    if (rateBand == CprRateBand.tooFast) return CprVoicePrompt.tooFast.banglaText;
    if (rateBand == CprRateBand.tooSlow) return CprVoicePrompt.tooSlow.banglaText;
    if (armsStraight == false) return CprVoicePrompt.straightenArms.banglaText;
    if (shouldersAligned == false) {
      return CprVoicePrompt.shoulderPosition.banglaText;
    }
    if (rateBand == CprRateBand.inRange) {
      return CprVoicePrompt.correctRate.banglaText;
    }
    return CprVoicePrompt.start.banglaText;
  }

  CprVoicePrompt? _selectVoicePrompt({
    required int timestampMs,
    required bool poorTracking,
    required bool tooSlow,
    required bool tooFast,
    required bool bendArms,
    required bool shoulderOff,
    required bool inRange,
  }) {
    if (_lastAnySpeechMs != null &&
        timestampMs - _lastAnySpeechMs! < minGlobalSpeechGapMs) {
      return null;
    }

    // Prioritized corrective conditions (only emitted when persistent & outside >= 10s cooldown).
    final candidates = <(CprVoicePrompt, bool)>[
      (CprVoicePrompt.poorTracking, poorTracking),
      (CprVoicePrompt.tooFast, tooFast),
      (CprVoicePrompt.tooSlow, tooSlow),
      (CprVoicePrompt.straightenArms, bendArms),
      (CprVoicePrompt.shoulderPosition, shoulderOff),
    ];

    for (final (prompt, isActive) in candidates) {
      if (!isActive) continue;
      final started = _issueStartMs[prompt];
      if (started == null || timestampMs - started < persistenceMs) {
        continue;
      }
      final lastSpoken = _lastSpokenMs[prompt];
      if (lastSpoken != null &&
          timestampMs - lastSpoken < repeatCorrectionCooldownMs) {
        continue;
      }
      _lastSpokenMs[prompt] = timestampMs;
      _lastAnySpeechMs = timestampMs;
      return prompt;
    }

    if (inRange &&
        _goodRateStartMs != null &&
        timestampMs - _goodRateStartMs! >= persistenceMs * 2) {
      final lastPraise = _lastSpokenMs[CprVoicePrompt.correctRate];
      if (lastPraise == null ||
          timestampMs - lastPraise >= correctPraiseCooldownMs) {
        _lastSpokenMs[CprVoicePrompt.correctRate] = timestampMs;
        _lastAnySpeechMs = timestampMs;
        return CprVoicePrompt.correctRate;
      }
    }

    return null;
  }
}

import 'dart:async';
import 'dart:convert';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

enum CoswaraAudioFilter {
  coughAll('Cough (all)', '"audio_type"=\'cough-heavy\' OR "audio_type"=\'cough-shallow\''),
  coughHeavy('Heavy cough', '"audio_type"=\'cough-heavy\''),
  coughShallow('Shallow cough', '"audio_type"=\'cough-shallow\''),
  all('All audio', null);

  const CoswaraAudioFilter(this.label, this.whereClause);

  final String label;
  final String? whereClause;
}

class CoswaraParticipantMetadata {
  const CoswaraParticipantMetadata({
    required this.participantId,
    required this.symptoms,
    required this.conditions,
    this.covidStatus,
    this.testStatus,
    this.vacc,
    this.age,
    this.gender,
    this.country,
  });

  final String participantId;
  final List<String> symptoms;
  final List<String> conditions;
  final String? covidStatus;
  final String? testStatus;
  final String? vacc;
  final int? age;
  final String? gender;
  final String? country;

  static const Map<String, String> _symptomLabels = {
    'cough': 'Cough',
    'fever': 'Fever',
    'cold': 'Cold / Rhinorrhea',
    'st': 'Sore throat',
    'bd': 'Breathing difficulty',
    'ftg': 'Fatigue',
    'mp': 'Muscle pain',
    'loss_of_smell': 'Loss of smell',
    'diarrhoea': 'Diarrhoea',
    'others_resp': 'Other respiratory symptom',
  };

  static const Map<String, String> _conditionLabels = {
    'asthma': 'Asthma',
    'cld': 'Chronic lung disease',
    'pneumonia': 'Pneumonia',
    'ht': 'Hypertension',
    'diabetes': 'Diabetes',
    'ihd': 'Ischemic heart disease',
  };

  static bool _isTruthyFlag(dynamic value) {
    if (value == true) return true;
    if (value is num) return value != 0;
    if (value is String) {
      final normalized = value.trim().toLowerCase();
      return normalized == 'true' || normalized == 'y' || normalized == 'yes' || normalized == '1';
    }
    return false;
  }

  factory CoswaraParticipantMetadata.fromJson(Map<String, dynamic> row) {
    final symptoms = <String>[
      for (final entry in _symptomLabels.entries)
        if (_isTruthyFlag(row[entry.key])) entry.value,
    ];
    final conditions = <String>[
      for (final entry in _conditionLabels.entries)
        if (_isTruthyFlag(row[entry.key])) entry.value,
      if (_isTruthyFlag(row['smoker'])) 'Smoker',
    ];
    return CoswaraParticipantMetadata(
      participantId: row['id']?.toString() ?? '',
      symptoms: symptoms,
      conditions: conditions,
      covidStatus: _cleanString(row['covid_status']),
      testStatus: _cleanString(row['test_status']),
      vacc: _cleanString(row['vacc']),
      age: row['a'] is num ? (row['a'] as num).toInt() : null,
      gender: _cleanString(row['g']),
      country: _cleanString(row['l_c']),
    );
  }
}

class CoswaraRecording {
  const CoswaraRecording({
    required this.rowIdx,
    required this.participantId,
    required this.audioType,
    required this.audioUrl,
    required this.audioMimeType,
    this.qualityScore,
    this.recordDate,
    this.covidStatus,
    this.age,
    this.gender,
    this.testStatus,
    this.vacc,
    this.country,
    this.metadata,
  });

  final int rowIdx;
  final String participantId;
  final String audioType;
  final String? audioUrl;
  final String? audioMimeType;
  final int? qualityScore;
  final String? recordDate;
  final String? covidStatus;
  final int? age;
  final String? gender;
  final String? testStatus;
  final String? vacc;
  final String? country;
  final CoswaraParticipantMetadata? metadata;

  String get effectiveCovidStatus =>
      covidStatus ?? metadata?.covidStatus ?? 'unknown';

  int? get effectiveAge => age ?? metadata?.age;

  String? get effectiveGender => gender ?? metadata?.gender;

  String? get effectiveCountry => country ?? metadata?.country;

  String? get effectiveTestStatus => testStatus ?? metadata?.testStatus;

  String? get effectiveVacc => vacc ?? metadata?.vacc;

  List<String> get reportedSymptoms => metadata?.symptoms ?? const [];

  List<String> get reportedConditions => metadata?.conditions ?? const [];

  CoswaraRecording copyWith({CoswaraParticipantMetadata? metadata}) {
    return CoswaraRecording(
      rowIdx: rowIdx,
      participantId: participantId,
      audioType: audioType,
      audioUrl: audioUrl,
      audioMimeType: audioMimeType,
      qualityScore: qualityScore,
      recordDate: recordDate,
      covidStatus: covidStatus,
      age: age,
      gender: gender,
      testStatus: testStatus,
      vacc: vacc,
      country: country,
      metadata: metadata ?? this.metadata,
    );
  }

  factory CoswaraRecording.fromRowJson(Map<String, dynamic> wrapper) {
    final row = (wrapper['row'] as Map?)?.cast<String, dynamic>() ?? wrapper;
    String? audioUrl;
    String? audioMimeType;
    final rawAudio = row['audio'];
    if (rawAudio is List && rawAudio.isNotEmpty && rawAudio.first is Map) {
      final first = (rawAudio.first as Map).cast<String, dynamic>();
      audioUrl = _cleanString(first['src']);
      audioMimeType = _cleanString(first['type']);
    } else if (rawAudio is Map) {
      final audioMap = rawAudio.cast<String, dynamic>();
      audioUrl = _cleanString(audioMap['src']);
      audioMimeType = _cleanString(audioMap['type']);
    }

    return CoswaraRecording(
      rowIdx: wrapper['row_idx'] is num ? (wrapper['row_idx'] as num).toInt() : 0,
      participantId: _cleanString(row['participant_id']) ?? 'unknown',
      audioType: _cleanString(row['audio_type']) ?? 'unknown',
      audioUrl: audioUrl,
      audioMimeType: audioMimeType,
      qualityScore: row['quality_score'] is num
          ? (row['quality_score'] as num).toInt()
          : null,
      recordDate: _cleanString(row['record_date']),
      covidStatus: _cleanString(row['covid_status']),
      age: row['age'] is num ? (row['age'] as num).toInt() : null,
      gender: _cleanString(row['gender']),
      testStatus: _cleanString(row['test_status']),
      vacc: _cleanString(row['vacc']),
      country: _cleanString(row['country']),
    );
  }
}

class CoswaraPageResult {
  const CoswaraPageResult({
    required this.recordings,
    required this.offset,
    required this.length,
    required this.totalRows,
    required this.metadataLoaded,
  });

  final List<CoswaraRecording> recordings;
  final int offset;
  final int length;
  final int totalRows;
  final bool metadataLoaded;
}

class CoswaraService {
  CoswaraService({http.Client? client}) : _client = client ?? http.Client();

  static const String baseUrl = 'https://datasets-server.huggingface.co';
  static const String datasetId = 'zzzzquq/coswara-data';
  static const int pageSize = 10;

  final http.Client _client;

  Uri buildAudioUri({
    required CoswaraAudioFilter filter,
    int offset = 0,
    int length = pageSize,
  }) {
    final where = filter.whereClause;
    if (where == null) {
      return Uri.parse('$baseUrl/rows').replace(
        queryParameters: {
          'dataset': datasetId,
          'config': 'audio',
          'split': 'train',
          'offset': '$offset',
          'length': '$length',
        },
      );
    }
    return Uri.parse('$baseUrl/filter').replace(
      queryParameters: {
        'dataset': datasetId,
        'config': 'audio',
        'split': 'train',
        'where': where,
        'offset': '$offset',
        'length': '$length',
      },
    );
  }

  Future<CoswaraPageResult> fetchRecordings({
    CoswaraAudioFilter filter = CoswaraAudioFilter.coughAll,
    int offset = 0,
    int length = pageSize,
  }) async {
    final uri = buildAudioUri(filter: filter, offset: offset, length: length);
    final payload = await _getJson(uri, timeout: const Duration(seconds: 25));

    final rawRows = (payload['rows'] as List<dynamic>? ?? [])
        .whereType<Map>()
        .map((item) => item.cast<String, dynamic>())
        .toList();
    final recordings = rawRows.map(CoswaraRecording.fromRowJson).toList();
    final totalRows = payload['num_rows_total'] is num
        ? (payload['num_rows_total'] as num).toInt()
        : offset + recordings.length;

    Map<String, CoswaraParticipantMetadata> metadataByParticipant = {};
    var metadataLoaded = false;
    final ids = recordings
        .map((item) => item.participantId)
        .where((id) => RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(id))
        .toSet()
        .toList();

    if (ids.isNotEmpty) {
      try {
        metadataByParticipant = await _fetchParticipantMetadata(ids);
        metadataLoaded = true;
      } catch (_) {
        // Keep audio rows usable even if optional symptom metadata fails.
      }
    }

    final enriched = recordings
        .map(
          (rec) => rec.copyWith(
            metadata: metadataByParticipant[rec.participantId],
          ),
        )
        .toList();

    return CoswaraPageResult(
      recordings: enriched,
      offset: offset,
      length: length,
      totalRows: totalRows,
      metadataLoaded: metadataLoaded,
    );
  }

  Future<Map<String, CoswaraParticipantMetadata>> _fetchParticipantMetadata(
    List<String> participantIds,
  ) async {
    final where = participantIds.map((id) => '"id"=\'$id\'').join(' OR ');
    final uri = Uri.parse('$baseUrl/filter').replace(
      queryParameters: {
        'dataset': datasetId,
        'config': 'metadata',
        'split': 'train',
        'where': where,
        'offset': '0',
        'length': '${participantIds.length + 5}',
      },
    );
    final payload = await _getJson(uri, timeout: const Duration(seconds: 12));
    final rows = (payload['rows'] as List<dynamic>? ?? [])
        .whereType<Map>()
        .map((item) => item.cast<String, dynamic>());
    final map = <String, CoswaraParticipantMetadata>{};
    for (final wrapper in rows) {
      final row = (wrapper['row'] as Map?)?.cast<String, dynamic>() ?? wrapper;
      final meta = CoswaraParticipantMetadata.fromJson(row);
      if (meta.participantId.isNotEmpty) {
        map[meta.participantId] = meta;
      }
    }
    return map;
  }

  Future<Map<String, dynamic>> _getJson(
    Uri uri, {
    required Duration timeout,
  }) async {
    final response = await _client
        .get(uri, headers: const {'Accept': 'application/json'})
        .timeout(timeout);

    dynamic decoded;
    try {
      decoded = jsonDecode(response.body);
    } on FormatException {
      throw Exception(
        'Coswara dataset API returned an invalid response (HTTP ${response.statusCode}).',
      );
    }
    if (decoded is! Map<String, dynamic>) {
      throw Exception('Coswara dataset API returned an unexpected payload.');
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final detail = decoded['error']?.toString();
      throw Exception(
        detail != null && detail.isNotEmpty
            ? detail
            : 'Coswara request failed (HTTP ${response.statusCode}).',
      );
    }
    return decoded;
  }

  void close() => _client.close();
}

String? _cleanString(dynamic value) {
  if (value == null) return null;
  final text = value.toString().trim();
  return text.isEmpty ? null : text;
}

class CoswaraScreen extends StatefulWidget {
  const CoswaraScreen({this.service, super.key});

  final CoswaraService? service;

  @override
  State<CoswaraScreen> createState() => _CoswaraScreenState();
}

class _CoswaraScreenState extends State<CoswaraScreen> {
  late final CoswaraService _service = widget.service ?? CoswaraService();
  late final bool _ownsService = widget.service == null;
  AudioPlayer? _player;
  final List<StreamSubscription<dynamic>> _playerSubs = [];

  CoswaraAudioFilter _filter = CoswaraAudioFilter.coughAll;
  int _offset = 0;
  CoswaraPageResult? _page;
  bool _loading = true;
  String? _error;

  int? _activeRowIdx;
  int? _bufferingRowIdx;
  PlayerState _playerState = PlayerState.stopped;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  String? _audioError;

  @override
  void initState() {
    super.initState();
    _loadPage(offset: 0);
  }

  AudioPlayer? _ensurePlayer() {
    if (_player != null) return _player;
    try {
      final player = AudioPlayer();
      _player = player;
      _playerSubs.add(
        player.onPlayerStateChanged.listen((state) {
          if (!mounted) return;
          setState(() {
            _playerState = state;
            if (state == PlayerState.playing ||
                state == PlayerState.paused ||
                state == PlayerState.completed ||
                state == PlayerState.stopped) {
              _bufferingRowIdx = null;
            }
          });
        }),
      );
      _playerSubs.add(
        player.onPositionChanged.listen((pos) {
          if (mounted) setState(() => _position = pos);
        }),
      );
      _playerSubs.add(
        player.onDurationChanged.listen((dur) {
          if (mounted) setState(() => _duration = dur);
        }),
      );
      _playerSubs.add(
        player.onPlayerComplete.listen((_) {
          if (!mounted) return;
          setState(() {
            _playerState = PlayerState.stopped;
            _position = Duration.zero;
          });
        }),
      );
    } catch (_) {
      // Allows graceful rendering in environments without audio plugin support.
    }
    return _player;
  }

  @override
  void dispose() {
    for (final sub in _playerSubs) {
      sub.cancel();
    }
    _player?.dispose();
    if (_ownsService) _service.close();
    super.dispose();
  }

  Future<void> _loadPage({required int offset}) async {
    await _stopAudio();
    setState(() {
      _loading = true;
      _error = null;
      _audioError = null;
      _offset = offset;
    });
    try {
      final result = await _service.fetchRecordings(
        filter: _filter,
        offset: offset,
      );
      if (!mounted) return;
      setState(() => _page = result);
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _stopAudio() async {
    if (_player != null &&
        (_activeRowIdx != null || _playerState != PlayerState.stopped)) {
      try {
        await _player?.stop();
      } catch (_) {}
    }
    if (!mounted) return;
    setState(() {
      _activeRowIdx = null;
      _bufferingRowIdx = null;
      _playerState = PlayerState.stopped;
      _position = Duration.zero;
      _duration = Duration.zero;
    });
  }

  Future<void> _togglePlay(CoswaraRecording rec) async {
    final url = rec.audioUrl;
    if (url == null || url.isEmpty) {
      setState(() => _audioError = 'Audio URL unavailable for this sample.');
      return;
    }
    final player = _ensurePlayer();
    if (player == null) {
      setState(
        () => _audioError = 'Audio playback is unavailable on this device.',
      );
      return;
    }

    setState(() => _audioError = null);
    try {
      if (_activeRowIdx == rec.rowIdx) {
        if (_playerState == PlayerState.playing) {
          await player.pause();
          return;
        }
        if (_playerState == PlayerState.paused) {
          await player.resume();
          return;
        }
      }

      setState(() {
        _activeRowIdx = rec.rowIdx;
        _bufferingRowIdx = rec.rowIdx;
        _position = Duration.zero;
        _duration = Duration.zero;
      });
      await player.stop();
      await player.play(UrlSource(url, mimeType: rec.audioMimeType));
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _bufferingRowIdx = null;
        _playerState = PlayerState.stopped;
        _audioError =
            'Could not play recording #${rec.rowIdx}: $error. Try refreshing the page if the signed URL expired.';
      });
    }
  }

  Future<void> _seek(Duration target) async {
    try {
      await _player?.seek(target);
    } catch (_) {}
  }

  String _formatDuration(Duration duration) {
    final totalSeconds = duration.inSeconds;
    final minutes = (totalSeconds ~/ 60).toString().padLeft(2, '0');
    final seconds = (totalSeconds % 60).toString().padLeft(2, '0');
    return '$minutes:$seconds';
  }

  String _formatStatus(String status) {
    return switch (status) {
      'healthy' => 'Healthy',
      'positive_mild' => 'COVID positive (mild)',
      'positive_moderate' => 'COVID positive (moderate)',
      'positive_asymp' => 'COVID positive (asymptomatic)',
      'resp_illness_not_identified' => 'Respiratory illness (unidentified)',
      'no_resp_illness_exposed' => 'Exposed (no respiratory illness)',
      'recovered_full' => 'Recovered (full)',
      _ => status.replaceAll('_', ' '),
    };
  }

  Color _statusColor(String status) {
    if (status.startsWith('positive')) return const Color(0xff9f3434);
    if (status == 'healthy' || status == 'recovered_full') {
      return const Color(0xff176c52);
    }
    return const Color(0xff8c5a14);
  }

  String _formatTestStatus(String? code) {
    return switch (code?.toLowerCase()) {
      'p' => 'Positive',
      'n' => 'Negative',
      'o' => 'Other / Pending',
      null => '',
      _ => code!,
    };
  }

  String _formatVaccination(String? code) {
    return switch (code?.toLowerCase()) {
      'y' => 'Vaccinated',
      'n' => 'Unvaccinated',
      'p' => 'Partially vaccinated',
      null => '',
      _ => code!,
    };
  }

  @override
  Widget build(BuildContext context) {
    final page = _page;
    final recordings = page?.recordings ?? const <CoswaraRecording>[];
    final totalRows = page?.totalRows ?? 0;
    final startNum = recordings.isEmpty ? 0 : _offset + 1;
    final endNum = _offset + recordings.length;
    final currentPage = (_offset ~/ CoswaraService.pageSize) + 1;
    final totalPages = totalRows == 0
        ? 1
        : ((totalRows - 1) ~/ CoswaraService.pageSize) + 1;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'RESPIRATORY LEARNING · COSWARA',
                style: TextStyle(
                  color: Color(0xff087f78),
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1.1,
                ),
              ),
              const SizedBox(height: 5),
              Text(
                'Listen to respiratory & cough audio.',
                style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                  color: const Color(0xff173b3a),
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 6),
              const Text(
                'Streamed directly from the public Coswara dataset on Hugging Face for auscultation practice.',
              ),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xffeef7f4),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.info_outline,
                      size: 18,
                      color: Color(0xff087f78),
                    ),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Dataset metadata (self-reported symptoms and COVID status) is provided strictly for educational learning, not as confirmed clinical diagnoses.',
                        style: TextStyle(fontSize: 12, color: Color(0xff315b56)),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              Card(
                margin: const EdgeInsets.only(bottom: 14),
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: CoswaraAudioFilter.values
                            .map(
                              (filter) => ChoiceChip(
                                label: Text(filter.label),
                                selected: _filter == filter,
                                onSelected: _loading
                                    ? null
                                    : (selected) {
                                        if (!selected || _filter == filter) {
                                          return;
                                        }
                                        setState(() => _filter = filter);
                                        _loadPage(offset: 0);
                                      },
                              ),
                            )
                            .toList(),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              _loading
                                  ? 'Loading recordings…'
                                  : totalRows > 0
                                  ? 'Showing $startNum–$endNum of $totalRows · Page $currentPage/$totalPages'
                                  : 'No recordings found',
                              style: const TextStyle(
                                fontSize: 12,
                                color: Color(0xff526764),
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          IconButton(
                            onPressed: _loading
                                ? null
                                : () => _loadPage(offset: _offset),
                            tooltip: 'Reload page',
                            icon: const Icon(Icons.refresh),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              if (_error != null)
                Card(
                  margin: const EdgeInsets.only(bottom: 14),
                  color: const Color(0xffffefed),
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          _error!,
                          style: const TextStyle(color: Color(0xff9f3434)),
                        ),
                        const SizedBox(height: 10),
                        FilledButton.icon(
                          onPressed: () => _loadPage(offset: _offset),
                          icon: const Icon(Icons.refresh),
                          label: const Text('Retry'),
                        ),
                      ],
                    ),
                  ),
                ),
              if (_audioError != null)
                Container(
                  margin: const EdgeInsets.only(bottom: 12),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xffffefed),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    _audioError!,
                    style: const TextStyle(color: Color(0xff9f3434)),
                  ),
                ),
              if (_loading)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 36),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (_error == null && recordings.isEmpty)
                const Card(
                  child: Padding(
                    padding: EdgeInsets.all(20),
                    child: Text(
                      'No Coswara recordings matched this filter on this page.',
                    ),
                  ),
                )
              else
                ...recordings.map((rec) => _buildRecordingCard(context, rec)),
              if (!_loading && recordings.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: _offset <= 0
                              ? null
                              : () => _loadPage(
                                  offset: (_offset - CoswaraService.pageSize)
                                      .clamp(0, totalRows),
                                ),
                          icon: const Icon(Icons.chevron_left),
                          label: const Text('Previous'),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: _offset + recordings.length >= totalRows
                              ? null
                              : () => _loadPage(
                                  offset: _offset + CoswaraService.pageSize,
                                ),
                          icon: const Icon(Icons.chevron_right),
                          label: const Text('Next 10'),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildRecordingCard(BuildContext context, CoswaraRecording rec) {
    final isActive = _activeRowIdx == rec.rowIdx;
    final isBuffering = _bufferingRowIdx == rec.rowIdx;
    final isPlaying = isActive && _playerState == PlayerState.playing;
    final statusColor = _statusColor(rec.effectiveCovidStatus);
    final shortId = rec.participantId.length > 8
        ? rec.participantId.substring(0, 8)
        : rec.participantId;
    final metaParts = <String>[
      if (rec.effectiveAge != null) '${rec.effectiveAge} yrs',
      if (rec.effectiveGender != null) rec.effectiveGender!,
      if (rec.effectiveCountry != null) rec.effectiveCountry!,
      if (rec.recordDate != null) rec.recordDate!,
      if (rec.qualityScore != null) 'Quality ${rec.qualityScore}/2',
    ];
    final testText = _formatTestStatus(rec.effectiveTestStatus);
    final vaccText = _formatVaccination(rec.effectiveVacc);
    final maxMs = _duration.inMilliseconds > 0
        ? _duration.inMilliseconds.toDouble()
        : 1.0;
    final currentMs = _position.inMilliseconds
        .clamp(0, maxMs.toInt())
        .toDouble();

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xffeaf4f1),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    rec.audioType,
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: Color(0xff087f78),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: statusColor.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      _formatStatus(rec.effectiveCovidStatus),
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: statusColor,
                      ),
                    ),
                  ),
                ),
                const Spacer(),
                Text(
                  '#${rec.rowIdx}',
                  style: const TextStyle(
                    fontSize: 12,
                    color: Color(0xff526764),
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              'Participant $shortId…',
              style: Theme.of(context).textTheme.titleSmall?.copyWith(
                color: const Color(0xff173b3a),
                fontWeight: FontWeight.w800,
              ),
            ),
            if (metaParts.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                metaParts.join(' · '),
                style: const TextStyle(fontSize: 12, color: Color(0xff526764)),
              ),
            ],
            if (testText.isNotEmpty || vaccText.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                [
                  if (testText.isNotEmpty) 'Test: $testText',
                  if (vaccText.isNotEmpty) 'Vaccination: $vaccText',
                ].join(' · '),
                style: const TextStyle(fontSize: 12, color: Color(0xff425754)),
              ),
            ],
            const SizedBox(height: 10),
            if (rec.reportedSymptoms.isNotEmpty) ...[
              const Text(
                'Reported symptoms:',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: Color(0xff173b3a),
                ),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: rec.reportedSymptoms
                    .map(
                      (symptom) => Chip(
                        label: Text(symptom),
                        visualDensity: VisualDensity.compact,
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                    )
                    .toList(),
              ),
            ] else
              Text(
                rec.metadata == null
                    ? 'Reported symptoms: Unavailable'
                    : 'Reported symptoms: None listed in Coswara record',
                style: const TextStyle(fontSize: 12, color: Color(0xff526764)),
              ),
            if (rec.reportedConditions.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                'Reported history: ${rec.reportedConditions.join(', ')}',
                style: const TextStyle(fontSize: 12, color: Color(0xff425754)),
              ),
            ],
            const SizedBox(height: 12),
            Row(
              children: [
                FilledButton.icon(
                  onPressed: rec.audioUrl == null || isBuffering
                      ? null
                      : () => _togglePlay(rec),
                  icon: isBuffering
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : Icon(isPlaying ? Icons.pause : Icons.play_arrow),
                  label: Text(
                    isBuffering
                        ? 'Loading…'
                        : isPlaying
                        ? 'Pause'
                        : isActive && _playerState == PlayerState.paused
                        ? 'Resume'
                        : 'Play audio',
                  ),
                ),
                if (isActive) ...[
                  const SizedBox(width: 8),
                  IconButton(
                    onPressed: _stopAudio,
                    tooltip: 'Stop playback',
                    icon: const Icon(Icons.stop_circle_outlined),
                  ),
                ],
                const Spacer(),
                if (isActive && _duration > Duration.zero)
                  Text(
                    '${_formatDuration(_position)} / ${_formatDuration(_duration)}',
                    style: const TextStyle(
                      fontSize: 12,
                      color: Color(0xff526764),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
              ],
            ),
            if (isActive && _duration > Duration.zero)
              Slider(
                value: currentMs,
                max: maxMs,
                onChanged: (value) =>
                    _seek(Duration(milliseconds: value.round())),
              ),
          ],
        ),
      ),
    );
  }
}

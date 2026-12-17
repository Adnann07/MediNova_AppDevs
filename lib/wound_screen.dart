import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

enum WoundCategory {
  surgical('Surgical wounds', 'surgical wound'),
  diabeticFoot('Diabetic foot ulcers', 'diabetic foot ulcer'),
  pressureUlcer('Pressure ulcers', 'pressure ulcer'),
  burns('Burns', 'skin burn wound'),
  chronicWound('Chronic wounds', 'chronic skin ulcer'),
  infectedWound('Infected wounds', 'infected wound');

  const WoundCategory(this.label, this.query);

  final String label;
  final String query;
}

class OpenIWoundRecord {
  const OpenIWoundRecord({
    required this.uid,
    required this.title,
    required this.imageUrl,
    required this.thumbUrl,
    required this.caption,
    required this.mention,
    required this.abstractText,
    required this.diagnoses,
    required this.outcomes,
    this.pmcid,
    this.pmid,
    this.authors,
    this.affiliate,
    this.journal,
    this.year,
    this.ccLicense,
    this.licenseType,
    this.licenseUrl,
    this.pmcUrl,
    this.pubMedUrl,
    this.openIUrl,
  });

  final String uid;
  final String title;
  final String imageUrl;
  final String thumbUrl;
  final String caption;
  final String mention;
  final String abstractText;
  final List<String> diagnoses;
  final List<String> outcomes;
  final String? pmcid;
  final String? pmid;
  final String? authors;
  final String? affiliate;
  final String? journal;
  final String? year;
  final String? ccLicense;
  final String? licenseType;
  final String? licenseUrl;
  final String? pmcUrl;
  final String? pubMedUrl;
  final String? openIUrl;

  String get licenseLabel {
    final cc = ccLicense?.trim();
    if (cc != null && cc.isNotEmpty) {
      return 'CC ${cc.toUpperCase()}';
    }
    return licenseType ?? 'Open-i / PMC';
  }

  factory OpenIWoundRecord.fromJson(Map<String, dynamic> json) {
    final imageMap = (json['image'] as Map?)?.cast<String, dynamic>() ?? const {};
    final meshMap = (json['MeSH'] as Map?)?.cast<String, dynamic>() ?? const {};
    final journalDate =
        (json['journal_date'] as Map?)?.cast<String, dynamic>() ?? const {};

    final largePath = _firstNonEmpty([
      json['imgLarge'],
      json['imgThumbLarge'],
      json['imgGrid150'],
      json['imgThumb'],
    ]);
    final thumbPath = _firstNonEmpty([
      json['imgGrid150'],
      json['imgThumbLarge'],
      json['imgThumb'],
      json['imgLarge'],
    ]);

    final diagnoses = <String>{
      ...((meshMap['major'] as List<dynamic>? ?? [])
          .map((e) => _cleanHtmlText(e.toString()))
          .where((e) => e.isNotEmpty)),
      ...((json['Problems'] as List<dynamic>? ?? [])
          .map((e) => _cleanHtmlText(e.toString()))
          .where((e) => e.isNotEmpty)),
    }.toList();

    final outcomes = (json['Outcome'] as List<dynamic>? ?? [])
        .whereType<Map>()
        .map((item) => _cleanHtmlText(item['#text']?.toString() ?? ''))
        .where((text) => text.isNotEmpty)
        .toList();

    final detailedPath = _nonEmpty(json['detailedQueryURL']);
    String? openIWebUrl;
    if (detailedPath != null) {
      final parsed = Uri.tryParse('https://openi.nlm.nih.gov$detailedPath');
      final imgId = parsed?.queryParameters['img'];
      if (imgId != null && imgId.isNotEmpty) {
        openIWebUrl = Uri.https('openi.nlm.nih.gov', '/detailedresult', {
          'img': imgId,
        }).toString();
      }
    }

    return OpenIWoundRecord(
      uid: _cleanHtmlText(json['uid']?.toString() ?? json['pmcid']?.toString() ?? ''),
      title: _cleanHtmlText(json['title']?.toString() ?? 'Open-i Medical Case'),
      imageUrl: OpenIWoundService.resolveOpenIUrl(largePath) ?? '',
      thumbUrl: OpenIWoundService.resolveOpenIUrl(thumbPath) ?? '',
      caption: _cleanHtmlText(imageMap['caption']?.toString() ?? ''),
      mention: _cleanHtmlText(imageMap['mention']?.toString() ?? ''),
      abstractText: _cleanHtmlText(json['abstract']?.toString() ?? ''),
      diagnoses: diagnoses,
      outcomes: outcomes,
      pmcid: _nonEmpty(json['pmcid']),
      pmid: _nonEmpty(json['pmid']),
      authors: _nonEmpty(json['authors']),
      affiliate: _nonEmpty(json['affiliate']),
      journal: _firstNonEmpty([json['journal_title'], json['journal_abbr']]),
      year: _nonEmpty(journalDate['year']),
      ccLicense: _nonEmpty(json['ccLicense']),
      licenseType: _nonEmpty(json['licenseType']),
      licenseUrl: OpenIWoundService.upgradeHttpUrl(_nonEmpty(json['licenseURL'])),
      pmcUrl: OpenIWoundService.upgradeHttpUrl(_nonEmpty(json['pmc_url'])),
      pubMedUrl: OpenIWoundService.upgradeHttpUrl(_nonEmpty(json['pubMed_url'])),
      openIUrl: openIWebUrl,
    );
  }
}

class OpenIWoundSearchResult {
  const OpenIWoundSearchResult({
    required this.records,
    required this.query,
    required this.start,
    required this.end,
    required this.total,
  });

  final List<OpenIWoundRecord> records;
  final String query;
  final int start;
  final int end;
  final int total;
}

class OpenIWoundService {
  OpenIWoundService({http.Client? client}) : _client = client ?? http.Client();

  static const String baseUrl = 'https://openi.nlm.nih.gov';
  static const int pageSize = 10;

  final http.Client _client;

  static String? resolveOpenIUrl(String? raw) {
    final value = raw?.trim();
    if (value == null || value.isEmpty) return null;
    if (value.startsWith('https://')) return value;
    if (value.startsWith('http://')) {
      return value.replaceFirst('http://', 'https://');
    }
    if (value.startsWith('/')) return '$baseUrl$value';
    return '$baseUrl/$value';
  }

  static String? upgradeHttpUrl(String? raw) {
    final value = raw?.trim();
    if (value == null || value.isEmpty) return null;
    if (value.startsWith('http://')) {
      return value.replaceFirst('http://', 'https://');
    }
    return value;
  }

  Uri buildSearchUri({
    required String query,
    int start = 1,
    int count = pageSize,
  }) {
    return Uri.parse('$baseUrl/api/search').replace(
      queryParameters: {
        'query': query.trim(),
        'm': '$start',
        'n': '$count',
      },
    );
  }

  Future<OpenIWoundSearchResult> searchWounds({
    required String query,
    int start = 1,
    int count = pageSize,
  }) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) {
      throw Exception('Enter a wound search term or choose a category.');
    }
    final uri = buildSearchUri(query: trimmed, start: start, count: count);
    final response = await _client
        .get(
          uri,
          headers: const {
            'Accept': 'application/json',
            'User-Agent': 'MediNovaEducationalSimulator/1.0',
          },
        )
        .timeout(const Duration(seconds: 20));

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception('Open-i API returned HTTP ${response.statusCode}.');
    }

    dynamic decoded;
    try {
      decoded = jsonDecode(response.body);
    } on FormatException {
      throw Exception(
        'Open-i API returned an invalid response (HTTP ${response.statusCode}).',
      );
    }
    if (decoded is! Map<String, dynamic>) {
      throw Exception('Open-i API returned an unexpected payload.');
    }

    final rawList = (decoded['list'] as List<dynamic>? ?? [])
        .whereType<Map>()
        .map((item) => item.cast<String, dynamic>());
    final records = rawList
        .map(OpenIWoundRecord.fromJson)
        .where((rec) => rec.imageUrl.isNotEmpty)
        .toList();

    final minIdx = decoded['min'] is num ? (decoded['min'] as num).toInt() : start;
    final maxIdx = decoded['max'] is num
        ? (decoded['max'] as num).toInt()
        : (start + records.length - 1).clamp(0, start + count);
    final total = decoded['total'] is num
        ? (decoded['total'] as num).toInt()
        : records.length;

    return OpenIWoundSearchResult(
      records: records,
      query: trimmed,
      start: minIdx,
      end: maxIdx,
      total: total,
    );
  }

  void close() => _client.close();
}

String? _nonEmpty(dynamic value) {
  if (value == null) return null;
  final text = value.toString().trim();
  return text.isEmpty ? null : text;
}

String? _firstNonEmpty(List<dynamic> candidates) {
  for (final candidate in candidates) {
    final text = _nonEmpty(candidate);
    if (text != null) return text;
  }
  return null;
}

String _cleanHtmlText(String raw) {
  if (raw.isEmpty) return '';
  return raw
      .replaceAll(RegExp(r'</(p|div|li|br)\s*>', caseSensitive: false), '\n')
      .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
      .replaceAll(RegExp(r'<[^>]*>'), '')
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .replaceAll('&apos;', "'")
      .replaceAll(RegExp(r'[ \t]+'), ' ')
      .replaceAll(RegExp(r'\n\s*\n+'), '\n\n')
      .trim();
}

class WoundAssessmentBrowserScreen extends StatefulWidget {
  const WoundAssessmentBrowserScreen({this.service, super.key});

  final OpenIWoundService? service;

  @override
  State<WoundAssessmentBrowserScreen> createState() =>
      _WoundAssessmentBrowserScreenState();
}

class _WoundAssessmentBrowserScreenState
    extends State<WoundAssessmentBrowserScreen> {
  late final OpenIWoundService _service = widget.service ?? OpenIWoundService();
  late final bool _ownsService = widget.service == null;
  final TextEditingController _queryController = TextEditingController(
    text: WoundCategory.surgical.query,
  );

  WoundCategory? _selectedCategory = WoundCategory.surgical;
  int _start = 1;
  OpenIWoundSearchResult? _result;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _search(start: 1);
  }

  @override
  void dispose() {
    _queryController.dispose();
    if (_ownsService) _service.close();
    super.dispose();
  }

  Future<void> _search({required int start}) async {
    final query = _queryController.text.trim();
    if (query.isEmpty) {
      setState(() => _error = 'Enter a wound search term or choose a category.');
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
      _start = start;
    });
    try {
      final res = await _service.searchWounds(query: query, start: start);
      if (!mounted) return;
      setState(() => _result = res);
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _selectCategory(WoundCategory category) {
    setState(() {
      _selectedCategory = category;
      _queryController.text = category.query;
    });
    _search(start: 1);
  }

  void _openDetail(OpenIWoundRecord record) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => WoundDetailScreen(record: record),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final res = _result;
    final records = res?.records ?? const <OpenIWoundRecord>[];
    final total = res?.total ?? 0;
    final startNum = records.isEmpty ? 0 : (res?.start ?? _start);
    final endNum = records.isEmpty ? 0 : (res?.end ?? (_start + records.length - 1));

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'NIH OPEN-I · WOUND ASSESSMENT',
                style: TextStyle(
                  color: Color(0xff087f78),
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1.1,
                ),
              ),
              const SizedBox(height: 5),
              Text(
                'Clinical wound training.',
                style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                  color: const Color(0xff173b3a),
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 6),
              const Text(
                'Browse published open-access wound images from NIH Open-i, submit your assessment, then reveal the original case caption and diagnosis.',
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
                        'Images and metadata are fetched live from NIH Open-i (U.S. National Library of Medicine) under each article’s open-access license. Educational practice only.',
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
                      TextField(
                        controller: _queryController,
                        maxLength: 120,
                        onChanged: (value) {
                          final trimmed = value.trim().toLowerCase();
                          WoundCategory? matched;
                          for (final cat in WoundCategory.values) {
                            if (cat.query == trimmed) {
                              matched = cat;
                              break;
                            }
                          }
                          if (matched != _selectedCategory) {
                            setState(() => _selectedCategory = matched);
                          }
                        },
                        onSubmitted: (_) => _search(start: 1),
                        decoration: const InputDecoration(
                          labelText: 'Search wound cases',
                          hintText: 'e.g. skin ulcer, burn, surgical wound',
                          counterText: '',
                        ),
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: WoundCategory.values
                            .map(
                              (category) => ChoiceChip(
                                label: Text(category.label),
                                selected: _selectedCategory == category,
                                onSelected: _loading
                                    ? null
                                    : (selected) {
                                        if (selected) _selectCategory(category);
                                      },
                              ),
                            )
                            .toList(),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: FilledButton.icon(
                              onPressed: _loading ? null : () => _search(start: 1),
                              icon: const Icon(Icons.search),
                              label: Text(_loading ? 'Searching…' : 'Search Open-i'),
                            ),
                          ),
                          const SizedBox(width: 8),
                          IconButton(
                            onPressed: _loading
                                ? null
                                : () => _search(start: _start),
                            tooltip: 'Reload page',
                            icon: const Icon(Icons.refresh),
                          ),
                        ],
                      ),
                      if (res != null && !_loading) ...[
                        const SizedBox(height: 10),
                        Text(
                          total > 0
                              ? 'Showing $startNum–$endNum of $total results for “${res.query}”'
                              : 'No results for “${res.query}”',
                          style: const TextStyle(
                            fontSize: 12,
                            color: Color(0xff526764),
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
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
                          onPressed: () => _search(start: _start),
                          icon: const Icon(Icons.refresh),
                          label: const Text('Retry'),
                        ),
                      ],
                    ),
                  ),
                ),
              if (_loading)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 36),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (_error == null && records.isEmpty)
                const Card(
                  child: Padding(
                    padding: EdgeInsets.all(20),
                    child: Text('No wound images found. Try another query or category.'),
                  ),
                )
              else
                ...records.map((rec) => _buildCard(context, rec)),
              if (!_loading && records.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: _start <= 1
                              ? null
                              : () => _search(
                                  start: (_start - OpenIWoundService.pageSize)
                                      .clamp(1, total > 0 ? total : 1),
                                ),
                          icon: const Icon(Icons.chevron_left),
                          label: const Text('Previous'),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: endNum >= total
                              ? null
                              : () => _search(
                                  start: _start + OpenIWoundService.pageSize,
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

  Widget _buildCard(BuildContext context, OpenIWoundRecord rec) {
    final previewCaption = rec.caption.isNotEmpty ? rec.caption : rec.title;
    return Card(
      margin: const EdgeInsets.only(bottom: 14),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _openDetail(rec),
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
                      rec.pmcid != null ? 'PMC${rec.pmcid}' : rec.uid,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: Color(0xff087f78),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xfff1f4f3),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      rec.licenseLabel,
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: Color(0xff425754),
                      ),
                    ),
                  ),
                  const Spacer(),
                  if (rec.year != null)
                    Text(
                      rec.year!,
                      style: const TextStyle(
                        fontSize: 12,
                        color: Color(0xff526764),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Container(
                  height: 190,
                  color: const Color(0xfff4f7f6),
                  child: Image.network(
                    rec.thumbUrl,
                    fit: BoxFit.contain,
                    loadingBuilder: (context, child, progress) {
                      if (progress == null) return child;
                      return const Center(child: CircularProgressIndicator());
                    },
                    errorBuilder: (context, error, stackTrace) => const Center(
                      child: Icon(
                        Icons.broken_image_outlined,
                        color: Color(0xff9f3434),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Text(
                previewCaption,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  color: const Color(0xff173b3a),
                  fontWeight: FontWeight.w700,
                ),
              ),
              if (rec.diagnoses.isNotEmpty) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: rec.diagnoses
                      .take(3)
                      .map(
                        (d) => Chip(
                          label: Text(d),
                          visualDensity: VisualDensity.compact,
                          materialTapTargetSize:
                              MaterialTapTargetSize.shrinkWrap,
                        ),
                      )
                      .toList(),
                ),
              ],
              const SizedBox(height: 10),
              FilledButton.icon(
                onPressed: () => _openDetail(rec),
                icon: const Icon(Icons.assignment_outlined),
                label: const Text('Inspect & assess wound'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class WoundDetailScreen extends StatefulWidget {
  const WoundDetailScreen({required this.record, super.key});

  final OpenIWoundRecord record;

  @override
  State<WoundDetailScreen> createState() => _WoundDetailScreenState();
}

class _WoundDetailScreenState extends State<WoundDetailScreen> {
  static const List<String> _observationTags = [
    'Erythema / warmth',
    'Exudate / slough',
    'Necrosis / eschar',
    'Granulation tissue',
    'Irregular / undermined edges',
    'Possible infection signs',
  ];

  final TextEditingController _assessmentController = TextEditingController();
  final Set<String> _selectedFindings = {};
  String? _submittedAssessment;
  bool _revealed = false;

  @override
  void dispose() {
    _assessmentController.dispose();
    super.dispose();
  }

  void _submitAndReveal() {
    final text = _assessmentController.text.trim();
    if (text.isEmpty && _selectedFindings.isEmpty) return;
    setState(() {
      _submittedAssessment = [
        if (_selectedFindings.isNotEmpty)
          'Observed signs: ${_selectedFindings.join(', ')}',
        if (text.isNotEmpty) text,
      ].join('\n\n');
      _revealed = true;
    });
  }

  void _revealDirectly() {
    setState(() => _revealed = true);
  }

  Future<void> _openExternal(String? url) async {
    if (url == null || url.isEmpty) return;
    final parsed = Uri.tryParse(url);
    if (parsed == null) return;
    await launchUrl(parsed, mode: LaunchMode.externalApplication);
  }

  @override
  Widget build(BuildContext context) {
    final rec = widget.record;
    return Scaffold(
      appBar: AppBar(
        title: Text(rec.pmcid != null ? 'Case PMC${rec.pmcid}' : 'Wound Case'),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Card(
                    margin: const EdgeInsets.only(bottom: 14),
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const Text(
                            'STEP 1 · INSPECT WOUND IMAGE (PINCH TO ZOOM)',
                            style: TextStyle(
                              color: Color(0xff087f78),
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 1.0,
                            ),
                          ),
                          const SizedBox(height: 10),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(12),
                            child: Container(
                              height: 280,
                              color: const Color(0xfff4f7f6),
                              child: InteractiveViewer(
                                minScale: 1.0,
                                maxScale: 5.0,
                                child: Image.network(
                                  rec.imageUrl,
                                  fit: BoxFit.contain,
                                  loadingBuilder: (context, child, progress) {
                                    if (progress == null) return child;
                                    return const Center(
                                      child: CircularProgressIndicator(),
                                    );
                                  },
                                  errorBuilder: (context, error, stackTrace) =>
                                      const Center(
                                        child: Text('Could not load wound image.'),
                                      ),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 10),
                          Text(
                            'Attribution: ${rec.authors ?? 'Open-i contributor'}'
                            '${rec.journal != null ? ' · ${rec.journal}' : ''}'
                            '${rec.year != null ? ' (${rec.year})' : ''}',
                            style: const TextStyle(
                              fontSize: 12,
                              color: Color(0xff526764),
                            ),
                          ),
                          const SizedBox(height: 4),
                          Wrap(
                            spacing: 8,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                'License: ${rec.licenseLabel}',
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: Color(0xff173b3a),
                                ),
                              ),
                              if (rec.licenseUrl != null)
                                TextButton(
                                  onPressed: () => _openExternal(rec.licenseUrl),
                                  child: const Text('View license'),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                  Card(
                    margin: const EdgeInsets.only(bottom: 14),
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const Text(
                            'STEP 2 · RECORD YOUR ASSESSMENT',
                            style: TextStyle(
                              color: Color(0xff087f78),
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 1.0,
                            ),
                          ),
                          const SizedBox(height: 8),
                          const Text(
                            'Note visible wound characteristics and your working differential before revealing the published article details.',
                          ),
                          const SizedBox(height: 10),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: _observationTags
                                .map(
                                  (tag) => FilterChip(
                                    label: Text(tag),
                                    selected: _selectedFindings.contains(tag),
                                    onSelected: _revealed
                                        ? null
                                        : (selected) {
                                            setState(() {
                                              if (selected) {
                                                _selectedFindings.add(tag);
                                              } else {
                                                _selectedFindings.remove(tag);
                                              }
                                            });
                                          },
                                  ),
                                )
                                .toList(),
                          ),
                          const SizedBox(height: 12),
                          TextField(
                            controller: _assessmentController,
                            enabled: !_revealed,
                            onChanged: (_) => setState(() {}),
                            maxLength: 2000,
                            minLines: 4,
                            maxLines: 8,
                            decoration: const InputDecoration(
                              labelText: 'Your clinical wound assessment',
                              hintText:
                                  'Describe tissue bed, wound margins, periwound skin, suspected etiology, and next clinical questions…',
                            ),
                          ),
                          const SizedBox(height: 10),
                          if (!_revealed) ...[
                            FilledButton.icon(
                              onPressed:
                                  _assessmentController.text.trim().isEmpty &&
                                      _selectedFindings.isEmpty
                                  ? null
                                  : _submitAndReveal,
                              icon: const Icon(Icons.fact_check_outlined),
                              label: const Text('Submit assessment & reveal case'),
                            ),
                            TextButton(
                              onPressed: _revealDirectly,
                              child: const Text('Skip assessment & reveal details'),
                            ),
                          ] else if (_submittedAssessment != null) ...[
                            Container(
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: const Color(0xffeaf7ef),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text(
                                    'Your submitted assessment',
                                    style: TextStyle(
                                      fontWeight: FontWeight.w800,
                                      color: Color(0xff176c52),
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  Text(_submittedAssessment!),
                                ],
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  if (_revealed)
                    Card(
                      margin: const EdgeInsets.only(bottom: 14),
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            const Text(
                              'STEP 3 · PUBLISHED CASE INFORMATION (NIH OPEN-I)',
                              style: TextStyle(
                                color: Color(0xff087f78),
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 1.0,
                              ),
                            ),
                            const SizedBox(height: 10),
                            Text(
                              rec.title,
                              style: Theme.of(context).textTheme.titleMedium
                                  ?.copyWith(
                                    color: const Color(0xff173b3a),
                                    fontWeight: FontWeight.w800,
                                  ),
                            ),
                            if (rec.caption.isNotEmpty) ...[
                              const SizedBox(height: 12),
                              const Text(
                                'Image caption',
                                style: TextStyle(
                                  fontWeight: FontWeight.w800,
                                  color: Color(0xff173b3a),
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(rec.caption),
                            ],
                            if (rec.diagnoses.isNotEmpty) ...[
                              const SizedBox(height: 12),
                              const Text(
                                'Indexed diagnoses & MeSH terms',
                                style: TextStyle(
                                  fontWeight: FontWeight.w800,
                                  color: Color(0xff173b3a),
                                ),
                              ),
                              const SizedBox(height: 6),
                              Wrap(
                                spacing: 6,
                                runSpacing: 6,
                                children: rec.diagnoses
                                    .map((d) => Chip(label: Text(d)))
                                    .toList(),
                              ),
                            ],
                            if (rec.mention.isNotEmpty) ...[
                              const SizedBox(height: 12),
                              const Text(
                                'Case context (figure mention)',
                                style: TextStyle(
                                  fontWeight: FontWeight.w800,
                                  color: Color(0xff173b3a),
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(rec.mention),
                            ],
                            if (rec.abstractText.isNotEmpty) ...[
                              const SizedBox(height: 12),
                              const Text(
                                'Case description / abstract',
                                style: TextStyle(
                                  fontWeight: FontWeight.w800,
                                  color: Color(0xff173b3a),
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(rec.abstractText),
                            ],
                            if (rec.outcomes.isNotEmpty) ...[
                              const SizedBox(height: 12),
                              const Text(
                                'Published outcomes',
                                style: TextStyle(
                                  fontWeight: FontWeight.w800,
                                  color: Color(0xff173b3a),
                                ),
                              ),
                              const SizedBox(height: 4),
                              ...rec.outcomes.map(
                                (o) => Padding(
                                  padding: const EdgeInsets.only(top: 4),
                                  child: Text('• $o'),
                                ),
                              ),
                            ],
                            const Divider(height: 24),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                if (rec.pmcUrl != null)
                                  OutlinedButton.icon(
                                    onPressed: () => _openExternal(rec.pmcUrl),
                                    icon: const Icon(Icons.open_in_new),
                                    label: const Text('PMC article'),
                                  ),
                                if (rec.pubMedUrl != null)
                                  OutlinedButton.icon(
                                    onPressed: () => _openExternal(rec.pubMedUrl),
                                    icon: const Icon(Icons.open_in_new),
                                    label: const Text('PubMed'),
                                  ),
                                if (rec.openIUrl != null)
                                  OutlinedButton.icon(
                                    onPressed: () => _openExternal(rec.openIUrl),
                                    icon: const Icon(Icons.open_in_new),
                                    label: const Text('Open-i record'),
                                  ),
                              ],
                            ),
                          ],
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
}

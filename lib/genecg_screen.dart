import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

enum GenEcgSubset {
  viewerDefault('Dataset Viewer (Default)', null),
  datasetA(
    'Dataset A · Clean ECGs',
    'Dataset_A_ECGs_without_imperfections',
  ),
  datasetB(
    'Dataset B · Imperfect ECGs',
    'Dataset_B_ECGs_with_imperfections',
  );

  const GenEcgSubset(this.label, this.folderName);

  final String label;
  final String? folderName;
}

class GenEcgRecord {
  const GenEcgRecord({
    required this.rowIdx,
    required this.imageUrl,
    required this.labelCode,
    required this.ecgId,
    required this.subsetName,
    required this.fileName,
    this.labelIndex,
    this.width,
    this.height,
    this.fileSizeBytes,
  });

  final int rowIdx;
  final String imageUrl;
  final String labelCode;
  final String ecgId;
  final String subsetName;
  final String fileName;
  final int? labelIndex;
  final int? width;
  final int? height;
  final int? fileSizeBytes;

  static String extractEcgId(String pathOrUrl) {
    final fileName = Uri.tryParse(pathOrUrl)?.pathSegments.lastOrNull ?? pathOrUrl;
    final match = RegExp(r'^(\d+)_hr_1R\.[a-zA-Z0-9]+$').firstMatch(fileName);
    if (match != null) return match.group(1)!;
    return fileName;
  }

  static String detectSubsetName(String pathOrUrl) {
    if (pathOrUrl.contains('Dataset_B_ECGs_with_imperfections')) {
      return 'Dataset B (Simulated photo imperfections)';
    }
    if (pathOrUrl.contains('Dataset_A_ECGs_without_imperfections')) {
      return 'Dataset A (Clean ECG render)';
    }
    return 'GenECG';
  }

  static String detectBatchFolder(String pathOrUrl, {String? fallback}) {
    final match = RegExp(r'/(\d{5})/[^/]+$').firstMatch(pathOrUrl);
    if (match != null) return match.group(1)!;
    return fallback ?? 'unknown';
  }

  factory GenEcgRecord.fromViewerRow(
    Map<String, dynamic> wrapper, {
    List<String> labelNames = const [],
  }) {
    final row = (wrapper['row'] as Map?)?.cast<String, dynamic>() ?? wrapper;
    final image = (row['image'] as Map?)?.cast<String, dynamic>() ?? const {};
    final src = image['src']?.toString().trim() ?? '';
    final labelIndex = row['label'] is num ? (row['label'] as num).toInt() : null;
    final labelFromNames =
        (labelIndex != null && labelIndex >= 0 && labelIndex < labelNames.length)
        ? labelNames[labelIndex]
        : null;
    final fileName = Uri.tryParse(src)?.pathSegments.lastOrNull ?? 'ecg.png';

    return GenEcgRecord(
      rowIdx: wrapper['row_idx'] is num ? (wrapper['row_idx'] as num).toInt() : 0,
      imageUrl: src,
      labelCode: detectBatchFolder(src, fallback: labelFromNames ?? labelIndex?.toString()),
      labelIndex: labelIndex,
      ecgId: extractEcgId(src),
      subsetName: detectSubsetName(src),
      fileName: fileName,
      width: image['width'] is num ? (image['width'] as num).toInt() : null,
      height: image['height'] is num ? (image['height'] as num).toInt() : null,
    );
  }

  factory GenEcgRecord.fromHubTreeEntry(
    Map<String, dynamic> entry, {
    required int index,
    required String batchCode,
    int? labelIndex,
  }) {
    final path = entry['path']?.toString().trim() ?? '';
    final fileName = path.split('/').last;
    final encodedPath = path.split('/').map(Uri.encodeComponent).join('/');
    return GenEcgRecord(
      rowIdx: index,
      imageUrl: '${GenEcgService.hubResolveBaseUrl}/$encodedPath',
      labelCode: batchCode,
      labelIndex: labelIndex,
      ecgId: extractEcgId(fileName),
      subsetName: detectSubsetName(path),
      fileName: fileName,
      fileSizeBytes: entry['size'] is num ? (entry['size'] as num).toInt() : null,
    );
  }
}

class GenEcgPageResult {
  const GenEcgPageResult({
    required this.records,
    required this.offset,
    required this.length,
    required this.totalRows,
    required this.sourceLabel,
  });

  final List<GenEcgRecord> records;
  final int offset;
  final int length;
  final int totalRows;
  final String sourceLabel;
}

class GenEcgService {
  GenEcgService({http.Client? client}) : _client = client ?? http.Client();

  static const String viewerBaseUrl = 'https://datasets-server.huggingface.co';
  static const String hubApiBaseUrl = 'https://huggingface.co/api/datasets';
  static const String hubResolveBaseUrl =
      'https://huggingface.co/datasets/edcci/GenECG/resolve/main';
  static const String datasetId = 'edcci/GenECG';
  static const int pageSize = 10;

  static const List<String> defaultBatchCodes = [
    '00000',
    '01000',
    '02000',
    '03000',
    '04000',
    '05000',
    '06000',
    '07000',
    '08000',
    '09000',
    '10000',
    '11000',
    '12000',
    '13000',
    '14000',
    '15000',
    '16000',
    '17000',
    '18000',
    '19000',
    '20000',
    '21000',
  ];

  final http.Client _client;
  List<String>? _cachedLabelNames;
  List<Map<String, dynamic>>? _cachedFirstRows;
  final Map<String, List<Map<String, dynamic>>> _cachedTreeEntries = {};

  Uri buildRowsUri({int offset = 0, int length = pageSize}) {
    return Uri.parse('$viewerBaseUrl/rows').replace(
      queryParameters: {
        'dataset': datasetId,
        'config': 'default',
        'split': 'train',
        'offset': '$offset',
        'length': '$length',
      },
    );
  }

  Uri buildFirstRowsUri() {
    return Uri.parse('$viewerBaseUrl/first-rows').replace(
      queryParameters: {
        'dataset': datasetId,
        'config': 'default',
        'split': 'train',
      },
    );
  }

  Uri buildInfoUri() {
    return Uri.parse('$viewerBaseUrl/info').replace(
      queryParameters: {'dataset': datasetId},
    );
  }

  Uri buildHubTreeUri({required String folder, required String batchCode}) {
    return Uri.parse(
      '$hubApiBaseUrl/$datasetId/tree/main/$folder/$batchCode',
    );
  }

  Future<List<String>> fetchLabelNames() async {
    if (_cachedLabelNames != null) return _cachedLabelNames!;
    try {
      final info = await _getJsonObject(
        buildInfoUri(),
        timeout: const Duration(seconds: 12),
      );
      final defaultInfo = (info['dataset_info'] as Map?)?['default'] as Map?;
      final labelFeature = (defaultInfo?['features'] as Map?)?['label'] as Map?;
      final names = (labelFeature?['names'] as List<dynamic>? ?? [])
          .map((e) => e.toString())
          .where((e) => e.isNotEmpty)
          .toList();
      if (names.isNotEmpty) {
        _cachedLabelNames = names;
        return names;
      }
    } catch (_) {
      // Fall back to known ClassLabel batch codes if /info is temporarily unavailable.
    }
    _cachedLabelNames = defaultBatchCodes;
    return defaultBatchCodes;
  }

  Future<GenEcgPageResult> fetchRecords({
    GenEcgSubset subset = GenEcgSubset.viewerDefault,
    String batchCode = '00000',
    int offset = 0,
    int length = pageSize,
  }) async {
    final labelNames = await fetchLabelNames();

    if (subset == GenEcgSubset.viewerDefault) {
      try {
        final rowsPayload = await _getJsonObject(
          buildRowsUri(offset: offset, length: length),
          timeout: const Duration(seconds: 12),
        );
        final rawRows = (rowsPayload['rows'] as List<dynamic>? ?? [])
            .whereType<Map>()
            .map((item) => item.cast<String, dynamic>())
            .toList();
        final totalRows = rowsPayload['num_rows_total'] is num
            ? (rowsPayload['num_rows_total'] as num).toInt()
            : offset + rawRows.length;
        return GenEcgPageResult(
          records: rawRows
              .map((row) => GenEcgRecord.fromViewerRow(row, labelNames: labelNames))
              .where((rec) => rec.imageUrl.isNotEmpty)
              .toList(),
          offset: offset,
          length: length,
          totalRows: totalRows,
          sourceLabel: 'Dataset Viewer (/rows)',
        );
      } catch (rowsError) {
        // Hugging Face Dataset Viewer /rows may return 501 on this dataset;
        // fall back cleanly to /first-rows for offsets < 100 or Hub /tree.
        if (offset + length <= 100) {
          final firstRows = await _loadFirstRows(labelNames);
          final end = (offset + length).clamp(0, firstRows.length);
          final start = offset.clamp(0, end);
          final slice = firstRows.sublist(start, end);
          return GenEcgPageResult(
            records: slice
                .map((row) => GenEcgRecord.fromViewerRow(row, labelNames: labelNames))
                .where((rec) => rec.imageUrl.isNotEmpty)
                .toList(),
            offset: offset,
            length: length,
            totalRows: firstRows.length,
            sourceLabel: 'Dataset Viewer (/first-rows)',
          );
        }
        // Beyond the 100-row viewer preview, read from Dataset A Hub tree.
        return _fetchFromHubTree(
          folder: GenEcgSubset.datasetA.folderName!,
          batchCode: batchCode,
          labelNames: labelNames,
          offset: offset,
          length: length,
        );
      }
    }

    return _fetchFromHubTree(
      folder: subset.folderName!,
      batchCode: batchCode,
      labelNames: labelNames,
      offset: offset,
      length: length,
    );
  }

  Future<List<Map<String, dynamic>>> _loadFirstRows(
    List<String> labelNames,
  ) async {
    if (_cachedFirstRows != null) return _cachedFirstRows!;
    final payload = await _getJsonObject(
      buildFirstRowsUri(),
      timeout: const Duration(seconds: 20),
    );
    final rows = (payload['rows'] as List<dynamic>? ?? [])
        .whereType<Map>()
        .map((item) => item.cast<String, dynamic>())
        .toList();
    _cachedFirstRows = rows;
    return rows;
  }

  Future<GenEcgPageResult> _fetchFromHubTree({
    required String folder,
    required String batchCode,
    required List<String> labelNames,
    required int offset,
    required int length,
  }) async {
    final cacheKey = '$folder/$batchCode';
    var entries = _cachedTreeEntries[cacheKey];
    if (entries == null) {
      final list = await _getJsonList(
        buildHubTreeUri(folder: folder, batchCode: batchCode),
        timeout: const Duration(seconds: 20),
      );
      entries = list
          .whereType<Map>()
          .map((item) => item.cast<String, dynamic>())
          .where(
            (item) =>
                item['type'] == 'file' &&
                (item['path']?.toString().toLowerCase().endsWith('.png') ?? false),
          )
          .toList();
      _cachedTreeEntries[cacheKey] = entries;
    }

    final total = entries.length;
    final start = offset.clamp(0, total);
    final end = (start + length).clamp(0, total);
    final labelIdx = labelNames.indexOf(batchCode);
    final records = <GenEcgRecord>[];
    for (var i = start; i < end; i++) {
      records.add(
        GenEcgRecord.fromHubTreeEntry(
          entries[i],
          index: i,
          batchCode: batchCode,
          labelIndex: labelIdx >= 0 ? labelIdx : null,
        ),
      );
    }

    return GenEcgPageResult(
      records: records,
      offset: start,
      length: length,
      totalRows: total,
      sourceLabel: 'Hugging Face Dataset ($folder/$batchCode)',
    );
  }

  Future<Map<String, dynamic>> _getJsonObject(
    Uri uri, {
    required Duration timeout,
  }) async {
    final decoded = await _getJson(uri, timeout: timeout);
    if (decoded is! Map<String, dynamic>) {
      throw Exception('GenECG API returned an unexpected object format.');
    }
    return decoded;
  }

  Future<List<dynamic>> _getJsonList(
    Uri uri, {
    required Duration timeout,
  }) async {
    final decoded = await _getJson(uri, timeout: timeout);
    if (decoded is! List<dynamic>) {
      throw Exception('GenECG API returned an unexpected list format.');
    }
    return decoded;
  }

  Future<dynamic> _getJson(Uri uri, {required Duration timeout}) async {
    final response = await _client
        .get(uri, headers: const {'Accept': 'application/json'})
        .timeout(timeout);

    dynamic decoded;
    try {
      decoded = jsonDecode(response.body);
    } on FormatException {
      throw Exception(
        'GenECG API returned an invalid response (HTTP ${response.statusCode}).',
      );
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final message = decoded is Map ? decoded['error']?.toString() : null;
      throw Exception(
        message != null && message.isNotEmpty
            ? message
            : 'GenECG request failed (HTTP ${response.statusCode}).',
      );
    }
    return decoded;
  }

  void close() => _client.close();
}

class GenEcgScreen extends StatefulWidget {
  const GenEcgScreen({this.service, super.key});

  final GenEcgService? service;

  @override
  State<GenEcgScreen> createState() => _GenEcgScreenState();
}

class _GenEcgScreenState extends State<GenEcgScreen> {
  late final GenEcgService _service = widget.service ?? GenEcgService();
  late final bool _ownsService = widget.service == null;

  GenEcgSubset _subset = GenEcgSubset.viewerDefault;
  String _batchCode = '00000';
  List<String> _batchOptions = GenEcgService.defaultBatchCodes;
  int _offset = 0;
  GenEcgPageResult? _page;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _initAndLoad();
  }

  @override
  void dispose() {
    if (_ownsService) _service.close();
    super.dispose();
  }

  Future<void> _initAndLoad() async {
    final labels = await _service.fetchLabelNames();
    if (mounted && labels.isNotEmpty) {
      setState(() {
        _batchOptions = labels;
        if (!_batchOptions.contains(_batchCode)) {
          _batchCode = _batchOptions.first;
        }
      });
    }
    await _loadPage(offset: 0);
  }

  Future<void> _loadPage({required int offset}) async {
    setState(() {
      _loading = true;
      _error = null;
      _offset = offset;
    });
    try {
      final result = await _service.fetchRecords(
        subset: _subset,
        batchCode: _batchCode,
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

  void _openFullscreenZoom(BuildContext context, GenEcgRecord record) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _GenEcgZoomViewerPage(record: record),
      ),
    );
  }

  String _formatSize(int? bytes) {
    if (bytes == null || bytes <= 0) return '';
    return '${(bytes / 1024).toStringAsFixed(0)} KB';
  }

  @override
  Widget build(BuildContext context) {
    final page = _page;
    final records = page?.records ?? const <GenEcgRecord>[];
    final totalRows = page?.totalRows ?? 0;
    final startNum = records.isEmpty ? 0 : _offset + 1;
    final endNum = _offset + records.length;
    final currentPage = (_offset ~/ GenEcgService.pageSize) + 1;
    final totalPages = totalRows == 0
        ? 1
        : ((totalRows - 1) ~/ GenEcgService.pageSize) + 1;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'ECG IMAGE ATLAS · GENECG',
                style: TextStyle(
                  color: Color(0xff087f78),
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1.1,
                ),
              ),
              const SizedBox(height: 5),
              Text(
                'Inspect 12-lead ECG recordings.',
                style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                  color: const Color(0xff173b3a),
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 6),
              const Text(
                'Streamed directly from Hugging Face edcci/GenECG (derived from PTB-XL). Pinch or tap any ECG to zoom.',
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
                        'Displays original GenECG image URLs, dataset ClassLabel batch codes (00000–21000), and PTB-XL ECG IDs directly from Hugging Face without generated diagnoses.',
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
                        children: GenEcgSubset.values
                            .map(
                              (subset) => ChoiceChip(
                                label: Text(subset.label),
                                selected: _subset == subset,
                                onSelected: _loading
                                    ? null
                                    : (selected) {
                                        if (!selected || _subset == subset) {
                                          return;
                                        }
                                        setState(() => _subset = subset);
                                        _loadPage(offset: 0);
                                      },
                              ),
                            )
                            .toList(),
                      ),
                      if (_subset != GenEcgSubset.viewerDefault) ...[
                        const SizedBox(height: 12),
                        DropdownButtonFormField<String>(
                          initialValue: _batchCode,
                          decoration: const InputDecoration(
                            labelText: 'Dataset ClassLabel / PTB-XL ID folder',
                          ),
                          items: _batchOptions
                              .map(
                                (code) => DropdownMenuItem(
                                  value: code,
                                  child: Text('Label $code (PTB-XL IDs)'),
                                ),
                              )
                              .toList(),
                          onChanged: _loading
                              ? null
                              : (value) {
                                  if (value == null || value == _batchCode) {
                                    return;
                                  }
                                  setState(() => _batchCode = value);
                                  _loadPage(offset: 0);
                                },
                        ),
                      ],
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              _loading
                                  ? 'Loading ECG images…'
                                  : totalRows > 0
                                  ? 'Showing $startNum–$endNum of $totalRows · Page $currentPage/$totalPages'
                                  : 'No ECG images found',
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
                      if (page != null && !_loading)
                        Text(
                          'Source: ${page.sourceLabel}',
                          style: const TextStyle(
                            fontSize: 11,
                            color: Color(0xff6b7e7b),
                          ),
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
              if (_loading)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 36),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (_error == null && records.isEmpty)
                const Card(
                  child: Padding(
                    padding: EdgeInsets.all(20),
                    child: Text('No GenECG records were returned for this page.'),
                  ),
                )
              else
                ...records.map((rec) => _buildRecordCard(context, rec)),
              if (!_loading && records.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: _offset <= 0
                              ? null
                              : () => _loadPage(
                                  offset: (_offset - GenEcgService.pageSize)
                                      .clamp(0, totalRows),
                                ),
                          icon: const Icon(Icons.chevron_left),
                          label: const Text('Previous'),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: _offset + records.length >= totalRows
                              ? null
                              : () => _loadPage(
                                  offset: _offset + GenEcgService.pageSize,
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

  Widget _buildRecordCard(BuildContext context, GenEcgRecord rec) {
    final dimensions = (rec.width != null && rec.height != null)
        ? '${rec.width}×${rec.height} px'
        : null;
    final sizeText = _formatSize(rec.fileSizeBytes);
    final metaLine = [
      'PTB-XL ECG ID: ${rec.ecgId}',
      ?dimensions,
      if (sizeText.isNotEmpty) sizeText,
      rec.fileName,
    ].join(' · ');

    return Card(
      margin: const EdgeInsets.only(bottom: 14),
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
                    rec.labelIndex != null
                        ? 'Label: ${rec.labelCode} (#${rec.labelIndex})'
                        : 'Label: ${rec.labelCode}',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: Color(0xff087f78),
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
            const SizedBox(height: 8),
            Text(
              rec.subsetName,
              style: Theme.of(context).textTheme.titleSmall?.copyWith(
                color: const Color(0xff173b3a),
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 3),
            Text(
              metaLine,
              style: const TextStyle(fontSize: 12, color: Color(0xff526764)),
            ),
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: Container(
                height: 220,
                color: const Color(0xfff4f7f6),
                child: GestureDetector(
                  onTap: () => _openFullscreenZoom(context, rec),
                  child: InteractiveViewer(
                    minScale: 1.0,
                    maxScale: 5.0,
                    child: Image.network(
                      rec.imageUrl,
                      fit: BoxFit.contain,
                      loadingBuilder: (context, child, progress) {
                        if (progress == null) return child;
                        return Center(
                          child: CircularProgressIndicator(
                            value: progress.expectedTotalBytes != null
                                ? progress.cumulativeBytesLoaded /
                                      progress.expectedTotalBytes!
                                : null,
                          ),
                        );
                      },
                      errorBuilder: (context, error, stackTrace) => Center(
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(
                                Icons.broken_image_outlined,
                                color: Color(0xff9f3434),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                'Could not load ECG image (${rec.fileName}).',
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: Color(0xff9f3434),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: () => _openFullscreenZoom(context, rec),
              icon: const Icon(Icons.zoom_in),
              label: const Text('Open zoomable ECG'),
            ),
          ],
        ),
      ),
    );
  }
}

class _GenEcgZoomViewerPage extends StatefulWidget {
  const _GenEcgZoomViewerPage({required this.record});

  final GenEcgRecord record;

  @override
  State<_GenEcgZoomViewerPage> createState() => _GenEcgZoomViewerPageState();
}

class _GenEcgZoomViewerPageState extends State<_GenEcgZoomViewerPage> {
  final TransformationController _controller = TransformationController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _zoomBy(double factor) {
    final currentScale = _controller.value.getMaxScaleOnAxis();
    final nextScale = (currentScale * factor).clamp(1.0, 8.0);
    _controller.value = Matrix4.diagonal3Values(nextScale, nextScale, 1.0);
  }

  void _resetZoom() {
    _controller.value = Matrix4.identity();
  }

  @override
  Widget build(BuildContext context) {
    final rec = widget.record;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text('ECG ${rec.ecgId} · Label ${rec.labelCode}'),
        actions: [
          IconButton(
            onPressed: () => _zoomBy(1.5),
            tooltip: 'Zoom in',
            icon: const Icon(Icons.zoom_in),
          ),
          IconButton(
            onPressed: () => _zoomBy(0.7),
            tooltip: 'Zoom out',
            icon: const Icon(Icons.zoom_out),
          ),
          IconButton(
            onPressed: _resetZoom,
            tooltip: 'Reset zoom',
            icon: const Icon(Icons.center_focus_strong_outlined),
          ),
        ],
      ),
      body: Column(
        children: [
          Container(
            width: double.infinity,
            color: const Color(0xff14201f),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            child: Text(
              '${rec.subsetName} · ${rec.fileName}'
              '${rec.width != null && rec.height != null ? ' · ${rec.width}×${rec.height} px' : ''}',
              style: const TextStyle(color: Colors.white70, fontSize: 12),
            ),
          ),
          Expanded(
            child: InteractiveViewer(
              transformationController: _controller,
              minScale: 0.8,
              maxScale: 8.0,
              boundaryMargin: const EdgeInsets.all(80),
              child: Center(
                child: Image.network(
                  rec.imageUrl,
                  fit: BoxFit.contain,
                  loadingBuilder: (context, child, progress) {
                    if (progress == null) return child;
                    return const Center(child: CircularProgressIndicator());
                  },
                  errorBuilder: (context, error, stackTrace) => const Center(
                    child: Text(
                      'Could not load ECG image.',
                      style: TextStyle(color: Colors.white70),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

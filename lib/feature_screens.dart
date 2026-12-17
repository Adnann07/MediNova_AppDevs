import 'package:flutter/material.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;
import 'package:url_launcher/url_launcher.dart';

import 'api_client.dart';
import 'pdf_materials.dart';

class _Page extends StatelessWidget {
  const _Page({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: children,
          ),
        ),
      ],
    );
  }
}

class _Heading extends StatelessWidget {
  const _Heading({required this.title, required this.description, this.kicker});

  final String title;
  final String description;
  final String? kicker;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (kicker != null)
            Text(
              kicker!.toUpperCase(),
              style: const TextStyle(
                color: Color(0xff087f78),
                fontSize: 11,
                fontWeight: FontWeight.w800,
                letterSpacing: 1.1,
              ),
            ),
          const SizedBox(height: 5),
          Text(
            title,
            style: Theme.of(context).textTheme.headlineSmall?.copyWith(
              color: const Color(0xff173b3a),
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 6),
          Text(description),
        ],
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.children, this.trailing});

  final String title;
  final List<Widget> children;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.only(bottom: 14),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      color: const Color(0xff173b3a),
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                ?trailing,
              ],
            ),
            const SizedBox(height: 12),
            ...children,
          ],
        ),
      ),
    );
  }
}

class _ErrorText extends StatelessWidget {
  const _ErrorText(this.message);

  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xffffefed),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(message, style: const TextStyle(color: Color(0xff9f3434))),
    );
  }
}

class PracticeScreen extends StatefulWidget {
  const PracticeScreen({required this.api, this.requestedCaseId, super.key});

  final MediNovaApi api;
  final String? requestedCaseId;

  @override
  State<PracticeScreen> createState() => _PracticeScreenState();
}

class _PracticeScreenState extends State<PracticeScreen> {
  final _question = TextEditingController();
  final _impression = TextEditingController();
  final _plan = TextEditingController();
  final _testName = TextEditingController();
  final _medicineName = TextEditingController();
  final _medicineReason = TextEditingController();
  final _tts = FlutterTts();
  final _speech = stt.SpeechToText();
  List<Map<String, dynamic>> _cases = [];
  List<Map<String, dynamic>> _messages = [];
  List<Map<String, dynamic>> _labOrders = [];
  List<Map<String, dynamic>> _medicineOrders = [];
  Map<String, dynamic>? _debrief;
  Map<String, dynamic>? _caseFile;
  String _difficulty = 'Standard';
  bool _loading = true;
  bool _working = false;
  bool _speaking = false;
  bool _listening = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadCases();
  }

  @override
  void didUpdateWidget(covariant PracticeScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.requestedCaseId != oldWidget.requestedCaseId &&
        widget.requestedCaseId != null) {
      _loadRequestedCase(widget.requestedCaseId!);
    }
  }

  @override
  void dispose() {
    _question.dispose();
    _impression.dispose();
    _plan.dispose();
    _testName.dispose();
    _medicineName.dispose();
    _medicineReason.dispose();
    _tts.stop();
    _speech.cancel();
    super.dispose();
  }

  Future<void> _loadCases() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final result = await widget.api.get('cases');
      final cases = (result['cases'] as List<dynamic>)
          .cast<Map<String, dynamic>>();
      if (cases.isEmpty) throw Exception('No practice case was returned.');
      if (mounted) {
        setState(() {
          _cases = cases;
          _caseFile = cases.first;
          _loading = false;
        });
      }
      if (widget.requestedCaseId != null) {
        await _loadRequestedCase(widget.requestedCaseId!);
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = error.toString();
          _loading = false;
        });
      }
    }
  }

  Future<void> _loadRequestedCase(String id) async {
    try {
      final result = await widget.api.get('cases/${Uri.encodeComponent(id)}');
      _setCase(result['case'] as Map<String, dynamic>);
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    }
  }

  void _setCase(Map<String, dynamic> item) {
    setState(() {
      _caseFile = item;
      _messages = [];
      _labOrders = [];
      _medicineOrders = [];
      _debrief = null;
      _question.clear();
      _impression.clear();
      _plan.clear();
      _error = null;
    });
  }

  Future<void> _generateCase() async {
    setState(() {
      _working = true;
      _error = null;
    });
    try {
      final result = await widget.api.post('cases/generate', {});
      final cases = (result['cases'] as List<dynamic>)
          .cast<Map<String, dynamic>>();
      if (cases.isNotEmpty) {
        setState(() => _cases = [..._cases, ...cases]);
        _setCase(cases.first);
      }
    } catch (error) {
      setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Map<String, dynamic> _replyFor(String question) {
    final topics = (_caseFile?['topics'] as List<dynamic>? ?? [])
        .cast<Map<String, dynamic>>();
    final normalized = question.toLowerCase().replaceAll(
      RegExp(r'[^a-z0-9]+'),
      ' ',
    );
    final onset = RegExp(
      r'how long|since when|onset|duration|when did',
    ).hasMatch(normalized);
    Map<String, dynamic>? topic;
    if (onset) {
      topic = topics.cast<Map<String, dynamic>?>().firstWhere(
        (item) => RegExp(
          r'onset|duration|timeline|time course',
        ).hasMatch('${item?['id']} ${item?['label']}'.toLowerCase()),
        orElse: () => null,
      );
    }
    topic ??= topics.cast<Map<String, dynamic>?>().firstWhere((item) {
      final keywords = (item?['keywords'] as List<dynamic>? ?? []);
      return keywords.any((keyword) {
        final clean = keyword
            .toString()
            .toLowerCase()
            .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
            .trim();
        return clean.isNotEmpty && ' $normalized '.contains(' $clean ');
      });
    }, orElse: () => null);
    if (topic == null) {
      return {
        'topic': 'rapport',
        'text':
            "I'm not quite sure. Could you ask me a little differently? I want to make sure I tell you the right thing.",
      };
    }
    final answer = topic['answer']?.toString() ?? '';
    final response = switch (_difficulty) {
      'Advanced' => '${answer.split(RegExp(r'[.!?]')).first}.',
      'Beginner' =>
        'Of course. $answer Is there anything else you would like to ask?',
      _ => answer,
    };
    return {'topic': topic['id'], 'text': response};
  }

  Future<void> _askPatient([String? suggestion]) async {
    final question = (suggestion ?? _question.text).trim();
    if (question.isEmpty || _debrief != null || _caseFile == null) return;
    final reply = _replyFor(question);
    setState(() {
      _messages = [
        ..._messages,
        {'role': 'doctor', 'content': question, 'topic': reply['topic']},
        {'role': 'patient', 'content': reply['text']},
      ];
      _question.clear();
    });
    await _speak(reply['text'].toString());
  }

  Future<void> _speak(String text) async {
    try {
      if (_speaking) {
        await _tts.stop();
        setState(() => _speaking = false);
        return;
      }

      setState(() => _speaking = true);
      await _tts.setLanguage('en-US');
      await _tts.setSpeechRate(0.47);
      await _tts.speak(text);
      if (mounted) setState(() => _speaking = false);
    } catch (error) {
      if (mounted) setState(() => _error = 'Speech playback failed: $error');
    }
  }

  Future<void> _toggleListening() async {
    if (_listening) {
      await _speech.stop();
      if (mounted) setState(() => _listening = false);
      return;
    }
    try {
      final available = await _speech.initialize(
        onError: (error) {
          if (mounted) {
            setState(() {
              _listening = false;
              _error = 'Speech recognition failed: ${error.errorMsg}';
            });
          }
        },
      );
      if (!available) {
        throw Exception('Speech recognition is unavailable on this device.');
      }
      setState(() {
        _listening = true;
        _error = null;
      });
      await _speech.listen(
        listenOptions: stt.SpeechListenOptions(
          localeId: 'en_US',
          listenFor: const Duration(seconds: 25),
          pauseFor: const Duration(seconds: 3),
        ),
        onResult: (result) {
          if (!mounted) return;
          setState(() => _question.text = result.recognizedWords);
          if (result.finalResult && result.recognizedWords.trim().isNotEmpty) {
            _speech.stop();
            setState(() => _listening = false);
            _askPatient(result.recognizedWords);
          }
        },
      );
    } catch (error) {
      if (mounted) {
        setState(() {
          _listening = false;
          _error = error.toString();
        });
      }
    }
  }

  Future<void> _orderLab() async {
    final caseId = _caseFile?['id']?.toString();
    final name = _testName.text.trim();
    if (caseId == null || name.isEmpty) return;
    setState(() {
      _working = true;
      _error = null;
    });
    try {
      final result = await widget.api.post('labs/order', {
        'caseId': caseId,
        'testName': name,
      });
      setState(() {
        _labOrders = [..._labOrders, result];
        _testName.clear();
      });
    } catch (error) {
      setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _orderMedicine() async {
    final caseId = _caseFile?['id']?.toString();
    final name = _medicineName.text.trim();
    final reason = _medicineReason.text.trim();
    if (caseId == null || name.isEmpty || reason.isEmpty) return;
    setState(() {
      _working = true;
      _error = null;
    });
    try {
      final result = await widget.api.post('medications/order', {
        'caseId': caseId,
        'medicationName': name,
        'reason': reason,
      });
      setState(() {
        _medicineOrders = [..._medicineOrders, result];
        _medicineName.clear();
        _medicineReason.clear();
      });
    } catch (error) {
      setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _submitAssessment() async {
    final item = _caseFile;
    if (item == null ||
        _impression.text.trim().isEmpty ||
        _plan.text.trim().isEmpty) {
      return;
    }
    setState(() {
      _working = true;
      _error = null;
    });
    try {
      final result = await widget.api.post('evaluate', {
        'caseId': item['id'],
        'difficulty': _difficulty,
        'impression': _impression.text.trim(),
        'clinicalPlan': _plan.text.trim(),
        'medicationOrders': _medicineOrders
            .map((order) => {'name': order['name'], 'reason': order['reason']})
            .toList(),
        'labOrders': _labOrders.map((order) => order['test_name']).toList(),
        'messages': _messages,
      });
      setState(() => _debrief = result);
    } catch (error) {
      setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_caseFile == null) {
      return _Page(
        children: [
          const _Heading(
            title: 'Practice room',
            description:
                'Meet a fictional patient and practice a structured interview.',
          ),
          if (_error != null) _ErrorText(_error!),
          FilledButton.icon(
            onPressed: _loadCases,
            icon: const Icon(Icons.refresh),
            label: const Text('Retry'),
          ),
        ],
      );
    }
    final item = _caseFile!;
    if (_debrief != null) return _buildDebrief(item);
    return _Page(
      children: [
        _Heading(
          kicker: 'A safe space to get it wrong',
          title: 'Practice room',
          description:
              'Meet a patient. Get curious. Learn from what you missed.',
        ),
        if (_error != null) _ErrorText(_error!),
        if (_cases.length > 1)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: DropdownButtonFormField<String>(
              initialValue: item['id'] as String,
              decoration: const InputDecoration(labelText: 'Practice case'),
              items: _cases
                  .map(
                    (caseItem) => DropdownMenuItem(
                      value: caseItem['id'] as String,
                      child: Text(caseItem['title']?.toString() ?? 'Case'),
                    ),
                  )
                  .toList(),
              onChanged: (id) {
                if (id == null) return;
                final selected = _cases.firstWhere(
                  (caseItem) => caseItem['id'] == id,
                );
                _setCase(selected);
              },
            ),
          ),
        _Section(
          title: 'Today’s patient',
          children: [
            Text(
              '${item['patient'] ?? 'Patient'}, ${item['age'] ?? ''} years old',
            ),
            const SizedBox(height: 4),
            Text(item['category']?.toString() ?? ''),
            const SizedBox(height: 12),
            Text(
              '“${item['opening'] ?? ''}”',
              style: const TextStyle(
                fontSize: 17,
                height: 1.5,
                fontStyle: FontStyle.italic,
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                const Text('Interview difficulty'),
                const SizedBox(width: 8),
                DropdownButton<String>(
                  value: _difficulty,
                  items: const ['Beginner', 'Standard', 'Advanced']
                      .map(
                        (value) =>
                            DropdownMenuItem(value: value, child: Text(value)),
                      )
                      .toList(),
                  onChanged: (value) =>
                      setState(() => _difficulty = value ?? 'Standard'),
                ),
              ],
            ),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: (item['suggested'] as List<dynamic>? ?? [])
                  .map(
                    (question) => ActionChip(
                      label: Text(question.toString()),
                      onPressed: () => _askPatient(question.toString()),
                    ),
                  )
                  .toList(),
            ),
          ],
        ),
        _Section(
          title: 'Interview',
          children: [
            if (_messages.isEmpty)
              const Text(
                'Start by asking the patient about their symptoms and history.',
              ),
            ..._messages.map(
              (message) => Align(
                alignment: message['role'] == 'doctor'
                    ? Alignment.centerRight
                    : Alignment.centerLeft,
                child: Container(
                  constraints: const BoxConstraints(maxWidth: 560),
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: message['role'] == 'doctor'
                        ? const Color(0xffeaf4f1)
                        : const Color(0xfff3f4f3),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Text(
                    '${message['role'] == 'doctor' ? 'You' : item['patient']}: ${message['content']}',
                  ),
                ),
              ),
            ),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _question,
                    onSubmitted: (_) => _askPatient(),
                    decoration: const InputDecoration(
                      hintText: 'Ask a question…',
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filled(
                  onPressed: () => _askPatient(),
                  icon: const Icon(Icons.send),
                  tooltip: 'Ask patient',
                ),
                IconButton(
                  onPressed: _toggleListening,
                  icon: Icon(_listening ? Icons.mic : Icons.mic_none),
                  tooltip: _listening ? 'Stop speaking' : 'Speak your question',
                ),
              ],
            ),
            if (_messages.isNotEmpty)
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: () => _speak(_messages.last['content'].toString()),
                  icon: Icon(_speaking ? Icons.stop : Icons.volume_up),
                  label: Text(_speaking ? 'Stop voice' : 'Play patient voice'),
                ),
              ),
          ],
        ),
        _Section(
          title: 'Simulated investigations',
          children: [
            const Text('Request text-based tests to reveal fictional results.'),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _testName,
                    decoration: const InputDecoration(labelText: 'Test name'),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filled(
                  onPressed: _working ? null : _orderLab,
                  icon: const Icon(Icons.add),
                ),
              ],
            ),
            ..._labOrders.map(
              (order) => ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.biotech_outlined),
                title: Text(order['test_name']?.toString() ?? 'Test'),
                subtitle: Text(
                  order['result']?.toString() ??
                      order['summary']?.toString() ??
                      '',
                ),
              ),
            ),
          ],
        ),
        _Section(
          title: 'Simulated medication reasoning',
          children: [
            const Text(
              'Educational orders only. Do not include doses; nothing is prescribed or dispensed.',
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _medicineName,
              decoration: const InputDecoration(labelText: 'Medicine name'),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _medicineReason,
              decoration: const InputDecoration(
                labelText: 'Reason for considering it',
              ),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: _working ? null : _orderMedicine,
              icon: const Icon(Icons.add),
              label: const Text('Add simulated order'),
            ),
            ..._medicineOrders.map(
              (order) => ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(order['name']?.toString() ?? 'Medicine'),
                subtitle: Text(
                  order['note']?.toString() ??
                      order['reason']?.toString() ??
                      '',
                ),
              ),
            ),
          ],
        ),
        _Section(
          title: 'Your clinical reasoning',
          children: [
            TextField(
              controller: _impression,
              onChanged: (_) => setState(() {}),
              minLines: 2,
              maxLines: 4,
              decoration: const InputDecoration(
                labelText: 'Working impression',
                hintText: 'State your reasoning and uncertainty.',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _plan,
              onChanged: (_) => setState(() {}),
              minLines: 3,
              maxLines: 6,
              decoration: const InputDecoration(
                labelText: 'Plan and safety considerations',
                hintText: 'Describe a cautious educational next step.',
              ),
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed:
                  _working ||
                      _impression.text.trim().isEmpty ||
                      _plan.text.trim().isEmpty ||
                      _messages
                          .where((message) => message['role'] == 'doctor')
                          .isEmpty ||
                      _labOrders.isEmpty
                  ? null
                  : _submitAssessment,
              icon: const Icon(Icons.fact_check_outlined),
              label: Text(_working ? 'Reviewing…' : 'Finish and review'),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: _working ? null : _generateCase,
              icon: const Icon(Icons.auto_awesome),
              label: Text(_working ? 'Generating…' : 'Generate another case'),
            ),
          ],
        ),
        const Text(
          'Fictional educational simulation only. Not for diagnosis or treatment.',
        ),
      ],
    );
  }

  Widget _buildDebrief(Map<String, dynamic> item) {
    final result = _debrief!;
    final references = (result['references'] as List<dynamic>? ?? [])
        .cast<Map<String, dynamic>>();
    return _Page(
      children: [
        _Heading(
          kicker: 'Simulation debrief',
          title: 'That’s what practice is for.',
          description:
              '${item['title']} · educational feedback, not clinical advice.',
        ),
        _Section(
          title: 'Overall feedback',
          children: [
            if (result['score'] != null)
              Text(
                '${result['score']} / 100',
                style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                  color: const Color(0xff087f78),
                  fontWeight: FontWeight.w800,
                ),
              ),
            Text(
              result['summary']?.toString() ??
                  result['score_rationale']?.toString() ??
                  'Review the feedback below.',
            ),
          ],
        ),
        for (final field in [
          'diagnosis_assessment',
          'investigation_assessment',
          'plan_assessment',
          'next_time',
        ])
          if (result[field] is String && (result[field] as String).isNotEmpty)
            _Section(
              title: field.replaceAll('_', ' ').toUpperCase(),
              children: [Text(result[field] as String)],
            ),
        if (result['strengths'] is List)
          _Section(
            title: 'What went well',
            children: (result['strengths'] as List<dynamic>)
                .map(
                  (entry) => Text('• ${entry is Map ? entry['text'] : entry}'),
                )
                .toList(),
          ),
        if (result['growth_areas'] is List)
          _Section(
            title: 'Consider next time',
            children: (result['growth_areas'] as List<dynamic>)
                .map(
                  (entry) => Text('• ${entry is Map ? entry['text'] : entry}'),
                )
                .toList(),
          ),
        if (references.isNotEmpty)
          _Section(
            title: 'Evidence references',
            children: references
                .map(
                  (reference) => ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(reference['title']?.toString() ?? 'Guideline'),
                    subtitle: Text(reference['publisher']?.toString() ?? ''),
                    trailing: const Icon(Icons.open_in_new),
                    onTap: () => _openUrl(reference['url']?.toString()),
                  ),
                )
                .toList(),
          ),
        FilledButton.icon(
          onPressed: () => setState(() {
            _debrief = null;
            _messages = [];
            _labOrders = [];
            _medicineOrders = [];
            _impression.clear();
            _plan.clear();
          }),
          icon: const Icon(Icons.replay),
          label: const Text('Practice this case again'),
        ),
      ],
    );
  }
}

Future<void> _openUrl(String? value) async {
  final uri = Uri.tryParse(value ?? '');
  if (uri == null ||
      !await launchUrl(uri, mode: LaunchMode.externalApplication)) {
    throw Exception('Could not open this link.');
  }
}

class DiscussionScreen extends StatefulWidget {
  const DiscussionScreen({required this.api, super.key});

  final MediNovaApi api;

  @override
  State<DiscussionScreen> createState() => _DiscussionScreenState();
}

class _DiscussionScreenState extends State<DiscussionScreen> {
  final _topic = TextEditingController();
  final _question = TextEditingController();
  final _tts = FlutterTts();
  final _speech = stt.SpeechToText();
  List<PdfMaterial> _files = [];
  Map<String, dynamic>? _session;
  Map<String, dynamic>? _discussion;
  List<Map<String, dynamic>> _papers = [];
  bool _preparing = false;
  bool _generating = false;
  bool _listening = false;
  String _status = '';
  String? _error;

  @override
  void dispose() {
    _topic.dispose();
    _question.dispose();
    _tts.stop();
    _speech.cancel();
    super.dispose();
  }

  Future<void> _pickFiles() async {
    try {
      final files = await pickPdfMaterials();
      if (mounted && files.isNotEmpty) {
        setState(() {
          _files = files;
          _session = null;
          _discussion = null;
          _papers = [];
          _status = '';
          _error = null;
        });
      }
    } catch (error) {
      setState(() => _error = error.toString());
    }
  }

  Future<void> _prepare() async {
    if (_files.isEmpty) return;
    setState(() {
      _preparing = true;
      _error = null;
      _discussion = null;
      _status = 'Extracting selectable PDF text…';
    });
    try {
      final pages = await extractPdfPages(
        _files,
        onProgress: (message) {
          if (mounted) setState(() => _status = message);
        },
      );
      final result = await widget.api.post('discussions', {'pages': pages});
      setState(() {
        _session = result;
        _status =
            'Ready · ${result['pageCount']} pages indexed into ${result['chunkCount']} passages.';
      });
    } catch (error) {
      setState(() {
        _status = '';
        _error = error.toString();
      });
    } finally {
      if (mounted) setState(() => _preparing = false);
    }
  }

  Future<void> _generate() async {
    final sessionId = _session?['sessionId'];
    if (sessionId == null || _topic.text.trim().isEmpty) return;
    setState(() {
      _generating = true;
      _error = null;
      _discussion = null;
      _papers = [];
    });
    try {
      final result = await widget.api.post('discussions/generate', {
        'sessionId': sessionId,
        'topic': _topic.text.trim(),
      });
      setState(() => _discussion = result);
      await _searchPapers(result['topic']?.toString() ?? _topic.text);
    } catch (error) {
      setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _generating = false);
    }
  }

  Future<void> _searchPapers(String query) async {
    try {
      final result = await widget.api.get(
        'research/arxiv',
        queryParameters: {'q': query},
      );
      if (mounted) {
        setState(
          () => _papers = (result['papers'] as List<dynamic>? ?? [])
              .cast<Map<String, dynamic>>(),
        );
      }
    } catch (error) {
      if (mounted) setState(() => _error = 'Research search: $error');
    }
  }

  Future<void> _continue() async {
    final sessionId = _session?['sessionId'];
    final current = _discussion;
    final question = _question.text.trim();
    if (sessionId == null || current == null || question.isEmpty) return;
    setState(() {
      _generating = true;
      _error = null;
    });
    try {
      final allTurns = (current['discussion'] as List<dynamic>)
          .cast<Map<String, dynamic>>();
      final previousTurns = allTurns
          .takeLast(30)
          .map(
            (turn) => {
              'speaker': turn['participant'] == true
                  ? 'participant'
                  : turn['speaker'],
              'text': turn['text'],
            },
          )
          .toList();
      final result = await widget.api.post('discussions/respond', {
        'sessionId': sessionId,
        'topic': current['topic'],
        'question': question,
        'previousTurns': previousTurns,
      });
      final addition = (result['discussion'] as List<dynamic>)
          .cast<Map<String, dynamic>>();
      final combinedSources = [
        ...((current['sources'] as List<dynamic>? ?? [])
            .cast<Map<String, dynamic>>()),
        ...((result['sources'] as List<dynamic>? ?? [])
            .cast<Map<String, dynamic>>()),
      ];
      final sourcesById = <String, Map<String, dynamic>>{
        for (final source in combinedSources) source['id'].toString(): source,
      };
      setState(() {
        _discussion = {
          ...current,
          'discussion': [
            ...allTurns,
            {
              'speaker': 'You',
              'role': 'Participant',
              'text': question,
              'citations': [],
              'participant': true,
            },
            ...addition,
          ],
          'sources': sourcesById.values.toList(),
        };
        _question.clear();
      });
      await _searchPapers('${current['topic']} $question');
    } catch (error) {
      setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _generating = false);
    }
  }

  Future<void> _speak(String text) async {
    try {
      await _tts.setLanguage('en-US');
      await _tts.setSpeechRate(0.45);
      await _tts.speak(text);
    } catch (error) {
      setState(() => _error = 'Voice playback failed: $error');
    }
  }

  Future<void> _toggleQuestionDictation() async {
    if (_listening) {
      await _speech.stop();
      if (mounted) setState(() => _listening = false);
      return;
    }
    try {
      final available = await _speech.initialize(
        onError: (error) {
          if (mounted) {
            setState(() {
              _listening = false;
              _error = 'Speech recognition failed: ${error.errorMsg}';
            });
          }
        },
      );
      if (!available) {
        throw Exception('Speech recognition is unavailable on this device.');
      }
      setState(() {
        _listening = true;
        _error = null;
      });
      await _speech.listen(
        listenOptions: stt.SpeechListenOptions(
          localeId: 'en_US',
          listenFor: const Duration(seconds: 30),
          pauseFor: const Duration(seconds: 4),
        ),
        onResult: (result) {
          if (mounted) {
            setState(() => _question.text = result.recognizedWords);
          }
        },
      );
    } catch (error) {
      if (mounted) {
        setState(() {
          _listening = false;
          _error = error.toString();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final discussion = _discussion;
    final turns = (discussion?['discussion'] as List<dynamic>? ?? [])
        .cast<Map<String, dynamic>>();
    final sources = (discussion?['sources'] as List<dynamic>? ?? [])
        .cast<Map<String, dynamic>>();
    final sourceById = <String, Map<String, dynamic>>{
      for (final source in sources) source['id'].toString(): source,
    };
    return _Page(
      children: [
        const _Heading(
          kicker: 'Evidence-grounded roundtable',
          title: 'Read closely. Think it through together.',
          description:
              'Upload de-identified learning material, set a topic, and discuss evidence with three fictional doctors.',
        ),
        if (_error != null) _ErrorText(_error!),
        _Section(
          title: '1 · Add learning material',
          children: [
            const Text(
              'Selectable text and scanned pages are parsed on-device. Extracted pages are uploaded for temporary indexing and retrieved excerpts may be sent to the configured AI provider. Use de-identified educational material only.',
            ),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: _preparing || _generating ? null : _pickFiles,
              icon: const Icon(Icons.attach_file),
              label: Text(
                _files.isEmpty
                    ? 'Choose up to 3 PDFs'
                    : '${_files.length} PDF(s) selected · choose again',
              ),
            ),
            ..._files.map(
              (file) => ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.picture_as_pdf_outlined),
                title: Text(file.name),
                subtitle: Text(
                  '${(file.size / (1024 * 1024)).toStringAsFixed(1)} MB',
                ),
              ),
            ),
            FilledButton.icon(
              onPressed: _files.isEmpty || _preparing ? null : _prepare,
              icon: const Icon(Icons.manage_search),
              label: Text(_preparing ? 'Preparing…' : 'Extract text and index'),
            ),
            if (_status.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(_status),
              ),
          ],
        ),
        if (_session != null)
          _Section(
            title: '2 · Set the discussion question',
            children: [
              TextField(
                controller: _topic,
                onChanged: (_) => setState(() {}),
                maxLength: 500,
                decoration: const InputDecoration(
                  labelText: 'Focused topic or question',
                ),
              ),
              const SizedBox(height: 8),
              FilledButton.icon(
                onPressed: _generating || _topic.text.trim().isEmpty
                    ? null
                    : _generate,
                icon: const Icon(Icons.auto_awesome),
                label: Text(
                  _generating ? 'Generating…' : 'Generate discussion',
                ),
              ),
            ],
          ),
        if (discussion != null)
          _Section(
            title: discussion['topic']?.toString() ?? 'Scientific discussion',
            children: [
              ...turns.map((turn) {
                final speaker = turn['speaker']?.toString() ?? 'Participant';
                final ids = (turn['citation_ids'] as List<dynamic>? ?? [])
                    .map((id) => id.toString())
                    .toList();
                return Container(
                  margin: const EdgeInsets.only(bottom: 12),
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: turn['participant'] == true
                        ? const Color(0xffeaf4f1)
                        : const Color(0xfff6f7f6),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              speaker,
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          if (turn['participant'] != true)
                            IconButton(
                              onPressed: () => _speak(turn['text'].toString()),
                              icon: const Icon(Icons.volume_up_outlined),
                              tooltip: 'Read this turn aloud',
                            ),
                        ],
                      ),
                      Text(
                        turn['text']?.toString() ?? '',
                        style: const TextStyle(height: 1.5),
                      ),
                      if (ids.isNotEmpty)
                        Wrap(
                          spacing: 6,
                          children: ids.where(sourceById.containsKey).map((id) {
                            final source = sourceById[id]!;
                            return ActionChip(
                              label: Text(
                                '${source['documentName']} · p.${source['pageNumber']}',
                              ),
                              onPressed: () => _showSource(context, source),
                            );
                          }).toList(),
                        ),
                    ],
                  ),
                );
              }),
              TextField(
                controller: _question,
                onChanged: (_) => setState(() {}),
                maxLength: 2000,
                minLines: 2,
                maxLines: 4,
                decoration: const InputDecoration(
                  labelText: 'Raise a question to continue the discussion',
                ),
              ),
              const SizedBox(height: 8),
              FilledButton.icon(
                onPressed: _generating || _question.text.trim().isEmpty
                    ? null
                    : _continue,
                icon: const Icon(Icons.pan_tool_alt_outlined),
                label: Text(_generating ? 'Preparing response…' : 'Raise hand'),
              ),
              IconButton(
                onPressed: _toggleQuestionDictation,
                icon: Icon(_listening ? Icons.mic : Icons.mic_none),
                tooltip: _listening ? 'Stop speaking' : 'Dictate a question',
              ),
            ],
          ),
        if (sources.isNotEmpty)
          _Section(
            title: 'Retrieved source passages',
            children: sources
                .map(
                  (source) => ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      '${source['documentName']} · page ${source['pageNumber']}',
                    ),
                    subtitle: Text(source['text']?.toString() ?? ''),
                  ),
                )
                .toList(),
          ),
        if (_papers.isNotEmpty)
          _Section(
            title: 'Related research papers',
            children: _papers
                .map(
                  (paper) => ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(paper['title']?.toString() ?? 'Research paper'),
                    subtitle: Text(
                      paper['summary']?.toString() ??
                          paper['abstract']?.toString() ??
                          '',
                    ),
                    trailing: const Icon(Icons.open_in_new),
                    onTap: () => _openUrl(paper['url']?.toString()),
                  ),
                )
                .toList(),
          ),
        const Text(
          'AI-generated educational discussion. Verify claims against the supplied source material.',
        ),
      ],
    );
  }

  void _showSource(BuildContext context, Map<String, dynamic> source) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: SingleChildScrollView(
            child: Text(
              '${source['documentName']} · page ${source['pageNumber']}\n\n${source['text']}',
            ),
          ),
        ),
      ),
    );
  }
}

extension<T> on Iterable<T> {
  Iterable<T> takeLast(int count) {
    final values = toList();
    return values.skip(values.length > count ? values.length - count : 0);
  }
}

class ImageAssessmentScreen extends StatefulWidget {
  const ImageAssessmentScreen({required this.api, super.key});

  final MediNovaApi api;

  @override
  State<ImageAssessmentScreen> createState() => _ImageAssessmentScreenState();
}

class _ImageAssessmentScreenState extends State<ImageAssessmentScreen> {
  final _query = TextEditingController(text: 'chest x-ray case report');
  final _interpretation = TextEditingController();
  List<Map<String, dynamic>> _cases = [];
  int _caseIndex = 0;
  Map<String, dynamic>? _source;
  Map<String, dynamic>? _assessment;
  bool _loading = false;
  bool _submitting = false;
  bool _imageFailed = false;
  String? _error;

  Map<String, dynamic>? get _current =>
      _cases.isEmpty ? null : _cases[_caseIndex];

  @override
  void initState() {
    super.initState();
    _search();
  }

  @override
  void dispose() {
    _query.dispose();
    _interpretation.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final query = _query.text.trim();
    if (query.isEmpty) return;
    setState(() {
      _loading = true;
      _error = null;
      _assessment = null;
      _cases = [];
      _interpretation.clear();
      _imageFailed = false;
    });
    try {
      final result = await widget.api.get(
        'image-assessment/search',
        queryParameters: {'query': query},
      );
      setState(() {
        _cases = (result['cases'] as List<dynamic>? ?? [])
            .cast<Map<String, dynamic>>();
        _source = result['source'] as Map<String, dynamic>?;
        _caseIndex = 0;
      });
    } catch (error) {
      setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _submit() async {
    final current = _current;
    if (current == null || _interpretation.text.trim().isEmpty) return;
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      final result = await widget.api.post('image-assessment/submit', {
        'caseId': current['id'],
        'interpretation': _interpretation.text.trim(),
      });
      setState(() => _assessment = result);
    } catch (error) {
      setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  void _select(int index) {
    setState(() {
      _caseIndex = index;
      _imageFailed = false;
      _assessment = null;
      _interpretation.clear();
      _error = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final current = _current;
    final assessment = _assessment;
    return _Page(
      children: [
        const _Heading(
          kicker: 'Open-i · published medical images',
          title: 'Read the image. Then reveal the evidence.',
          description:
              'Describe a published medical image before comparing your interpretation with its source metadata. This app does not analyze image pixels.',
        ),
        if (_error != null) _ErrorText(_error!),
        _Section(
          title: 'Search Open-i',
          children: [
            TextField(
              controller: _query,
              maxLength: 120,
              onSubmitted: (_) => _search(),
              decoration: const InputDecoration(labelText: 'Search phrase'),
            ),
            const SizedBox(height: 8),
            FilledButton.icon(
              onPressed: _loading ? null : _search,
              icon: const Icon(Icons.search),
              label: Text(_loading ? 'Searching…' : 'Find images'),
            ),
            if (_source?['warning'] is String &&
                (_source!['warning'] as String).isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(_source!['warning'].toString()),
              ),
          ],
        ),
        if (_loading)
          const Center(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: CircularProgressIndicator(),
            ),
          ),
        if (!_loading && current != null) ...[
          _Section(
            title: 'Image ${_caseIndex + 1} of ${_cases.length}',
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  onPressed: _cases.length < 2
                      ? null
                      : () => _select(
                          (_caseIndex + _cases.length - 1) % _cases.length,
                        ),
                  icon: const Icon(Icons.chevron_left),
                  tooltip: 'Previous image',
                ),
                IconButton(
                  onPressed: _cases.length < 2
                      ? null
                      : () => _select((_caseIndex + 1) % _cases.length),
                  icon: const Icon(Icons.chevron_right),
                  tooltip: 'Next image',
                ),
              ],
            ),
            children: [
              if (_imageFailed)
                const Text(
                  'This image is temporarily unavailable. Try another image.',
                )
              else
                ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: Image.network(
                    current['imageUrl']?.toString() ?? '',
                    fit: BoxFit.contain,
                    loadingBuilder: (context, child, progress) =>
                        progress == null
                        ? child
                        : const SizedBox(
                            height: 220,
                            child: Center(child: CircularProgressIndicator()),
                          ),
                    errorBuilder: (context, error, stackTrace) {
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        if (mounted) setState(() => _imageFailed = true);
                      });
                      return const SizedBox(
                        height: 160,
                        child: Center(child: Text('Image unavailable.')),
                      );
                    },
                  ),
                ),
              const SizedBox(height: 12),
              Text(
                'Image served by ${current['imageProvider'] ?? 'Open-i'}, U.S. National Library of Medicine.',
              ),
            ],
          ),
          _Section(
            title: 'Your interpretation',
            children: [
              const Text(
                'Describe visible features cautiously. The feedback compares your text with article metadata; it does not inspect the image itself.',
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _interpretation,
                onChanged: (_) => setState(() {}),
                maxLength: 3000,
                minLines: 5,
                maxLines: 9,
                decoration: const InputDecoration(
                  hintText: 'What do you observe? What remains uncertain?',
                ),
              ),
              const SizedBox(height: 8),
              FilledButton.icon(
                onPressed:
                    _submitting ||
                        _imageFailed ||
                        _interpretation.text.trim().isEmpty
                    ? null
                    : _submit,
                icon: const Icon(Icons.fact_check_outlined),
                label: Text(
                  _submitting ? 'Reviewing…' : 'Submit interpretation',
                ),
              ),
            ],
          ),
        ],
        if (!_loading && current == null && _error == null)
          const _Section(
            title: 'No images found',
            children: [Text('Try another search phrase.')],
          ),
        if (assessment != null)
          _Section(
            title: 'Compare with published information',
            children: [
              Text(
                assessment['feedbackLabel']?.toString() ??
                    'AI educational feedback',
              ),
              const SizedBox(height: 8),
              Text(assessment['feedback']?.toString() ?? ''),
              const SizedBox(height: 12),
              _feedbackList('What aligns', assessment['strengths']),
              _feedbackList('Consider next', assessment['nextConsiderations']),
              const Divider(),
              Text(
                assessment['reference']?['title']?.toString() ??
                    'Published article title not supplied',
              ),
              if (assessment['reference']?['caption'] is String)
                Text('Figure caption: ${assessment['reference']['caption']}'),
              if (assessment['reference']?['clinicalInformation'] is String)
                Text(
                  'Article context: ${assessment['reference']['clinicalInformation']}',
                ),
              if (assessment['source']?['articleUrl'] is String)
                TextButton.icon(
                  onPressed: () =>
                      _openUrl(assessment['source']['articleUrl'].toString()),
                  icon: const Icon(Icons.open_in_new),
                  label: const Text('Open linked article'),
                ),
              const Text(
                'Educational feedback only. No verified reference diagnosis is provided; this is not a definitive grade or clinical opinion.',
              ),
            ],
          ),
      ],
    );
  }
}

Widget _feedbackList(String title, dynamic items) {
  final values = (items as List<dynamic>? ?? []).map((item) => item.toString());
  return Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: const TextStyle(fontWeight: FontWeight.w800)),
        ...values.map(
          (item) => Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text('• $item'),
          ),
        ),
      ],
    ),
  );
}

class ReportAssessmentScreen extends StatefulWidget {
  const ReportAssessmentScreen({required this.api, super.key});

  final MediNovaApi api;

  @override
  State<ReportAssessmentScreen> createState() => _ReportAssessmentScreenState();
}

class _ReportAssessmentScreenState extends State<ReportAssessmentScreen> {
  final _interpretation = TextEditingController();
  Map<String, dynamic>? _sample;
  Map<String, dynamic>? _assessment;
  bool _loading = true;
  bool _submitting = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadSample();
  }

  @override
  void dispose() {
    _interpretation.dispose();
    super.dispose();
  }

  Future<void> _loadSample() async {
    setState(() {
      _loading = true;
      _error = null;
      _sample = null;
      _assessment = null;
      _interpretation.clear();
    });
    try {
      final result = await widget.api.get('report-assessment/sample');
      setState(() => _sample = result);
    } catch (error) {
      setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _submit() async {
    final sample = _sample;
    if (sample == null || _interpretation.text.trim().isEmpty) return;
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      final result = await widget.api.post('report-assessment/submit', {
        'sessionId': sample['sessionId'],
        'interpretation': _interpretation.text.trim(),
      });
      setState(() => _assessment = result);
    } catch (error) {
      setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final sample = _sample;
    final report = sample?['report'] as Map<String, dynamic>?;
    final assessment = _assessment;
    return _Page(
      children: [
        const _Heading(
          kicker: 'HL7 FHIR · CBC · AI feedback',
          title: 'Interpret the report. Then review the evidence.',
          description:
              'Practice with a published FHIR laboratory example. It is sample data, not a real patient report.',
        ),
        if (_error != null) _ErrorText(_error!),
        if (_loading)
          const Center(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: CircularProgressIndicator(),
            ),
          ),
        if (report != null) ...[
          _Section(
            title: report['title']?.toString() ?? 'FHIR CBC report',
            children: [
              Text(
                '${report['panel'] ?? ''} · Status: ${report['status'] ?? 'unknown'}',
              ),
              const Divider(),
              ...((report['observations'] as List<dynamic>? ?? [])
                  .cast<Map<String, dynamic>>()
                  .map(
                    (observation) => ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(observation['name']?.toString() ?? ''),
                      subtitle: Text(
                        [
                          'Value: ${observation['value'] ?? ''} ${observation['unit'] ?? ''}',
                          'Reference: ${(observation['referenceRanges'] as List<dynamic>? ?? []).join('; ').isEmpty ? 'Not supplied' : (observation['referenceRanges'] as List<dynamic>).join('; ')}',
                        ].join('\n'),
                      ),
                    ),
                  )),
              if (sample?['source']?['type'] == 'local-fallback')
                const Text(
                  'The public HL7 sample could not be loaded; these values are from a documented local copy.',
                ),
            ],
          ),
          _Section(
            title: 'Your interpretation',
            children: [
              const Text(
                'Summarize notable results, compare them with supplied ranges, and state what the report does or does not establish.',
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _interpretation,
                onChanged: (_) => setState(() {}),
                maxLength: 3000,
                minLines: 5,
                maxLines: 8,
                decoration: const InputDecoration(
                  hintText:
                      'Write a cautious interpretation of the laboratory values…',
                ),
              ),
              const SizedBox(height: 8),
              FilledButton.icon(
                onPressed: _submitting || _interpretation.text.trim().isEmpty
                    ? null
                    : _submit,
                icon: const Icon(Icons.fact_check_outlined),
                label: Text(
                  _submitting ? 'Reviewing…' : 'Submit interpretation',
                ),
              ),
            ],
          ),
        ],
        if (assessment != null)
          _Section(
            title: 'Report interpretation feedback',
            children: [
              Text(
                assessment['feedbackLabel']?.toString() ??
                    'AI educational feedback',
              ),
              const SizedBox(height: 8),
              Text('Provider: ${assessment['provider'] ?? 'AI'}'),
              const SizedBox(height: 8),
              if (assessment['verifiedInterpretation'] is Map<String, dynamic>)
                Text(
                  'FHIR-provided reference: ${assessment['verifiedInterpretation']['text']}',
                )
              else
                const Text(
                  'No verified interpretation was supplied by this FHIR example. The feedback is AI-generated educational feedback, not a reference diagnosis.',
                ),
              const SizedBox(height: 8),
              Text(assessment['feedback']?.toString() ?? ''),
              const SizedBox(height: 12),
              _feedbackList('What aligns', assessment['strengths']),
              _feedbackList('Consider next', assessment['nextConsiderations']),
              TextButton.icon(
                onPressed: () =>
                    _openUrl(assessment['source']?['url']?.toString()),
                icon: const Icon(Icons.open_in_new),
                label: const Text('Open the official HL7 example'),
              ),
            ],
          ),
        OutlinedButton.icon(
          onPressed: _loading ? null : _loadSample,
          icon: const Icon(Icons.refresh),
          label: const Text('Load another sample'),
        ),
        const Text(
          'Educational simulation only · not for diagnosis or treatment.',
        ),
      ],
    );
  }
}

class MaterialCaseScreen extends StatefulWidget {
  const MaterialCaseScreen({
    required this.api,
    required this.onPractice,
    super.key,
  });

  final MediNovaApi api;
  final ValueChanged<String> onPractice;

  @override
  State<MaterialCaseScreen> createState() => _MaterialCaseScreenState();
}

class _MaterialCaseScreenState extends State<MaterialCaseScreen> {
  List<PdfMaterial> _files = [];
  Map<String, dynamic>? _session;
  Map<String, dynamic>? _demo;
  bool _busy = false;
  String _status = '';
  String? _error;

  Future<void> _pickFiles() async {
    try {
      final files = await pickPdfMaterials();
      if (mounted && files.isNotEmpty) {
        setState(() {
          _files = files;
          _session = null;
          _demo = null;
          _status = '';
          _error = null;
        });
      }
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    }
  }

  Future<void> _createCase() async {
    if (_files.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
      _demo = null;
      _status = 'Extracting text from selected PDFs…';
    });
    try {
      final pages = await extractPdfPages(
        _files,
        onProgress: (message) {
          if (mounted) setState(() => _status = message);
        },
      );
      _status = 'Indexing selected passages…';
      final session = await widget.api.post('discussions', {'pages': pages});
      _session = session;
      setState(
        () => _status = 'Generating a fictional case from source passages…',
      );
      final demo = await widget.api.post('cases/from-material', {
        'sessionId': session['sessionId'],
      });
      setState(() {
        _demo = demo;
        _status =
            'Generated from ${(demo['sources'] as List<dynamic>? ?? []).length} source passages.';
      });
    } catch (error) {
      setState(() {
        _error = error.toString();
        _status = '';
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final demo = _demo;
    final caseData = demo?['case'] as Map<String, dynamic>?;
    final sources = (demo?['sources'] as List<dynamic>? ?? [])
        .cast<Map<String, dynamic>>();
    return _Page(
      children: [
        const _Heading(
          kicker: 'Retrieval-augmented case generation',
          title: 'Build a case from your material.',
          description:
              'Generate a fictional patient case and two simulated text investigations grounded in selected learning material.',
        ),
        if (_error != null) _ErrorText(_error!),
        _Section(
          title: 'Add learning material',
          children: [
            const Text(
              'Selectable text and scanned pages are parsed on-device. Extracted pages are uploaded for temporary indexing and retrieved excerpts may be sent to the configured AI provider. Use de-identified educational material only.',
            ),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: _busy ? null : _pickFiles,
              icon: const Icon(Icons.picture_as_pdf_outlined),
              label: Text(
                _files.isEmpty
                    ? 'Choose PDFs'
                    : '${_files.length} PDF(s) selected · choose again',
              ),
            ),
            ..._files.map(
              (file) => ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(file.name),
                subtitle: Text(
                  '${(file.size / (1024 * 1024)).toStringAsFixed(1)} MB',
                ),
              ),
            ),
            FilledButton.icon(
              onPressed: _busy || _files.isEmpty ? null : _createCase,
              icon: const Icon(Icons.auto_awesome),
              label: Text(
                _busy
                    ? 'Preparing…'
                    : _session == null
                    ? 'Extract material and generate a case'
                    : 'Generate another case',
              ),
            ),
            if (_status.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(_status),
              ),
          ],
        ),
        if (caseData != null) ...[
          _Section(
            title: caseData['title']?.toString() ?? 'Fictional practice case',
            children: [
              Text(
                '${caseData['category'] ?? 'Practice'} · ${caseData['age'] ?? ''} years old',
              ),
              const SizedBox(height: 10),
              Text('Case context\n${caseData['clinicalContext'] ?? ''}'),
              const SizedBox(height: 10),
              Text(
                '${caseData['patient'] ?? 'Patient'} says:\n“${caseData['opening'] ?? ''}”',
              ),
              const SizedBox(height: 10),
              ...(caseData['topics'] as List<dynamic>? ?? []).map(
                (topic) => ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(topic['label']?.toString() ?? ''),
                  subtitle: Text(topic['answer']?.toString() ?? ''),
                ),
              ),
              if (demo?['tests'] is List)
                ...(demo!['tests'] as List<dynamic>).map(
                  (test) => ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(test['name']?.toString() ?? 'Simulated test'),
                    subtitle: Text(
                      (test['findings'] as List<dynamic>? ?? [])
                          .map(
                            (finding) =>
                                '${finding['name']}: ${finding['value']}',
                          )
                          .join('\n'),
                    ),
                  ),
                ),
              Text('Learning note: ${caseData['learning'] ?? ''}'),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: () => widget.onPractice(caseData['id'].toString()),
                icon: const Icon(Icons.play_arrow),
                label: const Text('Practice this case'),
              ),
            ],
          ),
          _Section(
            title: 'Retrieved source passages',
            children: sources
                .map(
                  (source) => ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      '${source['documentName']} · p. ${source['pageNumber']}',
                    ),
                    subtitle: Text(source['text']?.toString() ?? ''),
                  ),
                )
                .toList(),
          ),
        ],
        const Text(
          'Generated symptoms and lab results are fictional, illustrative and not validated clinical advice.',
        ),
      ],
    );
  }
}

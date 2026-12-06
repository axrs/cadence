part of 'trace_command.dart';

/// Gives the [trace] as text: a summary, then the path, the issues and the settlement.
///
/// The [trace] is `StoredTrace.data`.
String traceText(Map<String, Object?> trace) {
  final steps = [
    for (final step in trace['steps'] as List<Object?>? ?? const []) ?step as Map<String, Object?>?,
  ];
  return terminalText(
    [
      _summaryLine(trace),
      '',
      'Path:',
      ..._pathLines(steps, trace['terminalNode']),
      '',
      'Issues:',
      ..._orNone(_issueLines(steps)),
      '',
      'Settlement:',
      ..._orNone([for (final step in steps) ?_settlementOf(step)]),
      '',
    ].join('\n'),
  );
}

/// Gives the first line of the text of the [trace]: the status, the terminal node, the endpoint, the duration and
/// the request id.
String _summaryLine(Map<String, Object?> trace) {
  final duration = trace['duration'];
  return [
    '${trace['status'] ?? '-'} at ${trace['terminalNode'] ?? '-'}',
    trace['endpoint'] ?? 'no route',
    if (duration is num) _millis(duration),
    'request ${trace['requestId'] ?? '-'}',
  ].join(' · ');
}

/// Gives a line for each node of the [steps]: the phase, the node and the answer. The [terminal] node has a mark.
List<String> _pathLines(List<Map<String, Object?>> steps, Object? terminal) => [
  for (final step in steps)
    if (step['type'] == 'node')
      '  ${'${step['phase'] ?? '-'}'.padRight(12)} ${'${step['node'] ?? '-'}'.padRight(28)} '
          '${step['answer'] ?? '-'}${step['node'] == terminal ? ' <' : ''}',
];

/// Gives a line for each issue of the [steps]: the code, the pointer, the message and the step.
List<String> _issueLines(List<Map<String, Object?>> steps) => [
  for (final step in steps)
    for (final issue in step['issues'] as List<Object?>? ?? const [])
      if (issue is Map<String, Object?>) _issueLine(step, issue),
];

/// Gives the line of the [issue] of the [step].
String _issueLine(Map<String, Object?> step, Map<String, Object?> issue) {
  final pointer = issue['pointer'];
  final message = issue['message'];
  return [
    '  ${issue['code'] ?? 'unknown'}',
    if (pointer is String && pointer.isNotEmpty) ' at $pointer',
    if (message != null) ': $message',
    ' (${step['node'] ?? step['type'] ?? '-'})',
  ].join();
}

/// Gives the line of the settlement of the [step], or `null` if the step is not a part of the settlement.
String? _settlementOf(Map<String, Object?> step) => switch (step['type']) {
  'work' => '  work ${step['kind'] ?? '-'}${step['workId'] == null ? '' : ' ${step['workId'] ?? ''}'}',
  'interceptor' => '  interceptor ${step['name'] ?? '-'}${step['calledNext'] == false ? ' (stopped the request)' : ''}',
  'safety_net' => '  safety net ${step['errorType'] ?? '-'}',
  'outbound' =>
    '  outbound ${step['service'] ?? '-'} ${step['method'] ?? '-'} ${step['route'] ?? '-'} '
        '${step['status'] ?? 'no status'} ${_millis(step['took'])}',
  'note' => '  note ${step['key'] ?? '-'} = ${jsonEncode(step['value'])}',
  _ => null,
};

/// Gives the [lines], or the line `none` if there are no lines.
List<String> _orNone(List<String> lines) => lines.isEmpty ? const ['  none'] : lines;

/// Gives the [text] with each C0 and C1 control character, except a line feed, as a `\u{..}` escape.
///
/// A trace has data from the client, for example the key of an unknown field. A control character in it can
/// operate the terminal, for example to change the clipboard. Thus write data from a server through this function.
String terminalText(String text) => text.replaceAllMapped(
  RegExp('[\x00-\x09\x0B-\x1F\x7F-\x9F]'),
  (match) => '\\u{${match[0]!.codeUnitAt(0).toRadixString(16)}}',
);

/// Gives the [micros] as milliseconds, for example `12.5 ms`, or `-` if [micros] is not a number.
String _millis(Object? micros) => micros is num ? '${(micros / 1000).toStringAsFixed(1)} ms' : '-';

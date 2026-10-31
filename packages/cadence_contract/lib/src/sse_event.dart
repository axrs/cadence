/// The fields of a Server-Sent Event that an item of a stream gives.
library;

/// An item of a stream that gives the fields of its Server-Sent Event.
///
/// Implement it in the class of an item, for example in the contracts package of an app. The other forms of a stream, for example NDJSON, do not use these fields.
abstract interface class SseEvent {
  /// The id of the event. A browser sends the last id in `Last-Event-ID` when it connects again. `null` gives no id.
  String? get eventId;

  /// The name of the event, for `addEventListener` in a browser. `null` gives the default name `message`.
  String? get eventType;

  /// The time that a browser waits before it connects again. `null` gives the default time of the browser.
  Duration? get retry;
}

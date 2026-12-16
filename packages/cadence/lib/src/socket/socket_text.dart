/// The text of a frame of a socket.
library;

import 'dart:convert';

import 'package:cadence_contract/cadence_contract.dart';

import '../codec/json_codec.dart';

/// Writes the Data [data] as the JSON text of one frame, with the JSON codec of the app.
///
/// The codec writes each kind of Data, for example a timestamp, bytes and a decimal. If a value is not Data, gives a
/// `Fail` with `Unexpected`. This method does not throw.
Checked<String> socketText(Object? data) =>
    const JsonCodec().encode(data).map((body) => utf8.decode(body.bytes ?? const []));

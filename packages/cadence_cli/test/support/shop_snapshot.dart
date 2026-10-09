import 'dart:convert';
import 'dart:io';

/// The contract snapshot of version 1 of the example shop.
Map<String, Object?> shopSnapshot() =>
    jsonDecode(File('../../examples/shop/shop_service/test/contracts/v1.snapshot.json').readAsStringSync())
        as Map<String, Object?>;

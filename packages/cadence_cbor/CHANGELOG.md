# Changelog

## 1.0.0

- fix: refuse a timestamp whose year in UTC is not from 0000 to 9999

## 0.4.0

- feature: name the optional arguments of the issue kinds
- feature: name the dependencies of the app deps in the test kit and the extensions
- fix: build the pointer of a value only when the encoder fails
- fix: refuse an object with too many keys, and seed the hash of the sets of a client
- feature: share the suites of the keysets, the filters and the codecs
- feature: share the limits and the scalars of the codecs

## 0.3.1

- fix: limit the number of values that a codec decodes
- fix: need an offset in the time of tag 0
- fix: need Dart 3.11 in each package and starter
- fix: limit the exponent of a CBOR decimal, the size of a bignum, and the range of a time

## 0.3.0

- feature: use the type of a simple app in the starters
- fix: clear the small DCM rules

## 0.2.0

- feature: give 422 to validation issues

## 0.1.0

- feature: add StreamedPayload for NDJSON, CBOR sequences and CSV
- feature: render problems as CBOR
- feature: add CborCodec

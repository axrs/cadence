# Changelog

## 1.0.0

## 0.4.0

- feature: put the data last in the arguments of the servers, adapters, codecs and generators
- feature: name the optional arguments of the issue kinds
- fix: build the pointer of a value only when the encoder fails
- fix: refuse an object with too many keys, and seed the hash of the sets of a client
- feature: share the suites of the keysets, the filters and the codecs
- feature: share the limits and the scalars of the codecs

## 0.3.2

- fix: give each reason one form, and follow the STE check

## 0.3.1

- fix: write any key and any text as XML instead of failing with 500
- fix: limit the number of values that a codec decodes
- fix: read xsi:nil="1" as null in the XML decoder
- fix: read an empty text as an empty object under fromText
- fix: need Dart 3.11 in each package and starter

## 0.3.0

- feature: use the type of a simple app in the starters
- feature: remove the call of a field
- fix: clear the small DCM rules
- fix: show no null in the texts of the other packages

## 0.2.0

- feature: give 422 to validation issues

## 0.1.0

- feature: render problems as XML
- feature: add XmlCodec

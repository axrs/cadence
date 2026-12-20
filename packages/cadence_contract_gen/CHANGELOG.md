# Changelog

## 1.0.0

- feature: write a sealed issue type for each endpoint in the typed client results
- fix: read the description of a field from a block comment
- fix: write a list in the path or a header of a generated toRequest as one text with commas
- feature: generate client responses in the client package, with the option endpoints

## 0.4.0

- feature: put the data last in the arguments of the servers, adapters, codecs and generators
- feature: put the data last in Schema.check
- feature: name the optional arguments of the issue kinds

## 0.3.1

- fix: report a nested Set as an error in the contract generator
- fix: escape the keys and wire names in generated contracts

## 0.3.0

- fix: load the plugin in the analysis server of Dart 3.14
- feature: remove the call of a field
- feature: read a field with value
- fix: give the name of a type in place of the default text
- fix: clear the small DCM rules
- fix: show no null in the texts of the command and the generator

## 0.2.0

- feature: generate the readers of PATCH contracts

## 0.1.0

- fix: write const for a request with no fields
- feature: generate IssueCatalog entries
- feature: generate client response types
- feature: generate toRequest and describe
- feature: generate equality and copyWith
- feature: add prefer_generated_contracts with a convert quick fix
- feature: add cadence_lints with no-throw rules
- feature: generate nested classes and unions
- feature: infer contract rules from Dart types
- feature: generate contracts for flat annotated classes

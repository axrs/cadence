/// The quick fix that changes a hand-written `RequestContract` into an annotated class.
library;

import 'package:analysis_server_plugin/edit/dart/correction_producer.dart';
import 'package:analysis_server_plugin/edit/dart/dart_fix_kind_priority.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/source/source_range.dart';
import 'package:analyzer_plugin/utilities/change_builder/change_builder_core.dart';
import 'package:analyzer_plugin/utilities/fixes/fixes.dart';

import 'contract_conversion.dart';

/// The quick fix of `prefer_generated_contracts` for a `RequestContract`. See `convertRequestContract`.
///
/// If the contract does not have the form that the conversion knows, the fix gives no change.
final class ConvertToAnnotations extends ResolvedCorrectionProducer {
  /// Makes the fix for the [context] of one diagnostic.
  ConvertToAnnotations({required super.context});

  /// The kind of the fix.
  static const kind = FixKind(
    'cadence.fix.convertToAnnotations',
    DartFixKindPriority.standard,
    'Convert the contract to an annotated class',
  );

  @override
  CorrectionApplicability get applicability => CorrectionApplicability.singleLocation;

  @override
  FixKind get fixKind => kind;

  @override
  Future<void> compute(ChangeBuilder builder) async {
    final creation = node.thisOrAncestorOfType<InstanceCreationExpression>();
    if (creation == null) return;
    final changes = convertRequestContract(
      creation,
      content: unitResult.content,
      fileName: file.split(RegExp(r'[/\\]')).last,
    );
    if (changes == null) return;
    await builder.addDartFileEdit(file, (edit) {
      for (final change in changes) {
        edit.addSimpleReplacement(SourceRange(change.offset, change.length), change.text);
      }
    });
  }
}

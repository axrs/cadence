# Example

Test a client against the real handlers, with no server:

<!-- sample: ../../../documentation/samples/test/clients_dart_client_test.dart#app -->
```dart
group('against the real handlers', () {
  late CadenceClient client;

  setUp(() {
    final app = MkApp<SharedNotesDeps>(
      routes: sharedNotesRoutes,
      dependencies: (notes: {'nte_1': const Note('Buy milk')}, ids: MkIds(['nte_2'])),
      authenticator: MkAuthenticator.as('usr_ana'),
    );
    client = notesClient(Uri.parse('https://notes.test'), app.wire);
  });

  test('a note loads with its ETag, and a missing note is missing', () async {
    expect(await loadNote(client, 'nte_1'), isA<NoteLoaded>().having((v) => v.note.text, 'text', 'Buy milk'));
    expect(await loadNote(client, 'nte_9'), isA<NoteMissing>());
  });

  test('a taken text comes back as the kind of the server, at its field', () async {
    expect(await submitNote(client, 'Call mum'), isEmpty);
    final fields = await submitNote(client, 'Buy milk');
    expect(fields['/body/text']!.single.kind, isA<TextTaken>().having((k) => k.text, 'text', 'Buy milk'));
  });
});
```

The samples package of the documentation runs this test. See
[The Dart client](../../../documentation/clients/dart-client.md).

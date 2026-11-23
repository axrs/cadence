/// The rule of an upload id, which each upload store uses.
library;

/// The maximum number of characters in an upload id.
const maxUploadIdLength = 100;

final _uploadId = RegExp('^[A-Za-z0-9_]{1,$maxUploadIdLength}\$');

/// Gives `true` if [text] is a correct upload id: 1 to [maxUploadIdLength] letters, digits or `_`.
///
/// A store uses an upload id in a file name or in the key of an object. An id with other characters is not safe
/// there. Each store uses this rule, so that an id that one store accepts is also correct for the other stores.
bool isUploadId(String text) => _uploadId.hasMatch(text);

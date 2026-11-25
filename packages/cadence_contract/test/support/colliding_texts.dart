/// Texts that have one `hashCode` in the Dart VM.
library;

/// The pairs of blocks of 4 characters. From the same state of the hash of the VM, the two blocks of a pair give the
/// same state. A search found them, from the state 0.
const _pairs = [
  ('05eu', '40wa'),
  ('Y8Df', '5CpA'),
  ('vcyy', 'zhw0'),
  ('aB7m', 'm2Za'),
  ('MYYv', 'MYnA'),
  ('ZVoa', 'qR0E'),
  ('vZ1a', 'V2qA'),
  ('GaDi', 'OWpa'),
  ('aj0p', 'TToA'),
  ('nmfe', 'rjRa'),
  ('dVyr', 'dVzA'),
  ('bVLx', 'bVeA'),
  ('T9Ya', 'tP9A'),
  ('DPxz', 'DPN0'),
  ('etTx', 'etmA'),
  ('dGNu', 'dGy0'),
];

/// Gives [count] different texts of 64 characters with one `hashCode` in the Dart VM. The maximum is 65,536.
///
/// Each text takes the first or the second block of each pair. The bits of its index choose the blocks.
List<String> collidingTexts(int count) => [
  for (var index = 0; index < count; index++)
    [for (final (bit, (first, second)) in _pairs.indexed) (index >> bit) & 1 == 0 ? first : second].join(),
];

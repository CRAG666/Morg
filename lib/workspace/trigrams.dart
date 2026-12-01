import 'dart:typed_data';

// A Bloom filter of the three-character substrings of a lowercase text: one
// bit per trigram, about two bits per character, so it is at most ~39% full.
// "Not set" proves the text lacks a term; "set" is checked against the text.
// A search then tests O(trigrams of the query) bits per note instead of
// scanning the note's characters.
Uint32List trigramSignature(String lower) {
  final bits = _bitsFor(lower.length);
  final signature = Uint32List(bits >> 5);
  for (var index = 0; index + 2 < lower.length; index++) {
    final bit = _hash(lower, index) & (bits - 1);
    signature[bit >> 5] |= 1 << (bit & 31);
  }
  return signature;
}

// Whether a text with this signature may contain the lowercase term; terms
// shorter than a trigram can't be ruled out.
bool mayContain(Uint32List signature, String lowerTerm) {
  final bits = signature.length << 5;
  for (var index = 0; index + 2 < lowerTerm.length; index++) {
    final bit = _hash(lowerTerm, index) & (bits - 1);
    if (signature[bit >> 5] & (1 << (bit & 31)) == 0) return false;
  }
  return true;
}

int _bitsFor(int length) {
  var bits = 256;
  while (bits < 2 * length && bits < 1 << 18) {
    bits <<= 1;
  }
  return bits;
}

int _hash(String text, int index) =>
    ((text.codeUnitAt(index) * 0x9E3779B1) ^
            (text.codeUnitAt(index + 1) * 0x85EBCA77) ^
            (text.codeUnitAt(index + 2) * 0xC2B2AE3D)) >>
        7 &
    0x3FFFFFFF;

// Shared eligibility guard for locally learned JSON property names.
// Names are persisted as primitive Hive keys, whose UTF-8 length is one byte;
// rejecting longer names here avoids storage corruption for Unicode names.
import 'dart:convert';

const maxBodyFieldNameBytes = 255;

bool isLearnableBodyFieldName(String name) =>
    name.isNotEmpty &&
    name.length <= maxBodyFieldNameBytes &&
    // A UTF-16 code unit needs at most three UTF-8 bytes. A surrogate
    // pair uses only four across both. Most names need no allocation.
    (name.length <= maxBodyFieldNameBytes ~/ 3 ||
        utf8.encode(name).length <= maxBodyFieldNameBytes);

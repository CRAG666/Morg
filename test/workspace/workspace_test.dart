import 'package:flutter_test/flutter_test.dart';
import 'package:morg/workspace/workspace.dart';

const _storage = 'content://com.android.externalstorage.documents/tree';

void main() {
  test('picked device folders map to their paths', () {
    expect(
      localPathForTree('$_storage/primary%3ANotes/document/primary%3ANotes'),
      '/storage/emulated/0/Notes',
    );
    expect(
      localPathForTree('$_storage/home%3ANotes/document/home%3ANotes'),
      '/storage/emulated/0/Documents/Notes',
    );
    expect(
      localPathForTree('$_storage/1A2B-3C4D%3A/document/1A2B-3C4D%3A'),
      '/storage/1A2B-3C4D',
    );
  });
}

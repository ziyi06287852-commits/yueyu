class IndexPair {
  const IndexPair(this.sourceIndex, this.targetIndex);

  final int sourceIndex;
  final int targetIndex;
}

/// 单调一对一匹配。平局时配对优先于跳过源侧，再优先于跳过译侧。
List<IndexPair> matchDp({
  required int sourceCount,
  required int targetCount,
  required bool Function(int sourceIndex, int targetIndex) pairAllowed,
  required int Function(int sourceIndex, int targetIndex) gain,
}) {
  final rows = sourceCount + 1;
  final cols = targetCount + 1;
  final table = List<List<int>>.generate(
    rows,
    (_) => List<int>.filled(cols, 0),
  );

  for (var i = 1; i <= sourceCount; i++) {
    for (var j = 1; j <= targetCount; j++) {
      var best = table[i - 1][j];
      if (table[i][j - 1] > best) best = table[i][j - 1];
      if (pairAllowed(i - 1, j - 1)) {
        final paired = table[i - 1][j - 1] + gain(i - 1, j - 1);
        if (paired >= best) best = paired;
      }
      table[i][j] = best;
    }
  }

  final reversed = <IndexPair>[];
  var i = sourceCount;
  var j = targetCount;
  while (i > 0 || j > 0) {
    if (i > 0 &&
        j > 0 &&
        pairAllowed(i - 1, j - 1) &&
        table[i][j] == table[i - 1][j - 1] + gain(i - 1, j - 1)) {
      reversed.add(IndexPair(i - 1, j - 1));
      i--;
      j--;
      continue;
    }
    if (i > 0 && table[i][j] == table[i - 1][j]) {
      i--;
      continue;
    }
    j--;
  }
  return reversed.reversed.toList();
}

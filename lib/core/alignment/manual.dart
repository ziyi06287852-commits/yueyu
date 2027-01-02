import 'models.dart';

class LayoutValidation {
  const LayoutValidation.ok() : error = null;
  const LayoutValidation.fail(this.error);

  final String? error;
  bool get isValid => error == null;
}

/// 校验手动布局是否覆盖作用域内全部可对齐段落，且块内连续、顺序不交叉。
LayoutValidation validateManualLayout({
  required List<String> sourceIds,
  required List<String> targetIds,
  required List<ManualBlock> blocks,
}) {
  final sourceSet = sourceIds.toSet();
  final targetSet = targetIds.toSet();
  final joinedSource = <String>[];
  final joinedTarget = <String>[];

  for (final block in blocks) {
    if (block.sourceParagraphIds.isEmpty && block.targetParagraphIds.isEmpty) {
      return const LayoutValidation.fail('EMPTY_BLOCK');
    }
    for (final id in block.sourceParagraphIds) {
      if (!sourceSet.contains(id)) {
        return const LayoutValidation.fail('UNKNOWN_ID');
      }
    }
    for (final id in block.targetParagraphIds) {
      if (!targetSet.contains(id)) {
        return const LayoutValidation.fail('UNKNOWN_ID');
      }
    }
    if (!_isContiguous(sourceIds, block.sourceParagraphIds) ||
        !_isContiguous(targetIds, block.targetParagraphIds)) {
      return const LayoutValidation.fail('NON_CONTIGUOUS');
    }
    joinedSource.addAll(block.sourceParagraphIds);
    joinedTarget.addAll(block.targetParagraphIds);
  }

  if (!_listEquals(joinedSource, sourceIds) ||
      !_listEquals(joinedTarget, targetIds)) {
    return const LayoutValidation.fail('COVERAGE');
  }
  return const LayoutValidation.ok();
}

ManualEditResult splitBlock({
  required List<AlignmentBlock> blocks,
  required int blockIndex,
  required int sourceCut,
  required int targetCut,
  required List<String> sourceIds,
  required List<String> targetIds,
}) {
  if (blockIndex < 0 || blockIndex >= blocks.length) {
    return const ManualEditResult.fail('INVALID_BLOCK_INDEX');
  }
  final block = blocks[blockIndex];
  if (sourceCut < 0 ||
      sourceCut > block.sourceParagraphIds.length ||
      targetCut < 0 ||
      targetCut > block.targetParagraphIds.length) {
    return const ManualEditResult.fail('INVALID_CUT');
  }

  final firstSource = block.sourceParagraphIds.sublist(0, sourceCut);
  final firstTarget = block.targetParagraphIds.sublist(0, targetCut);
  final secondSource = block.sourceParagraphIds.sublist(sourceCut);
  final secondTarget = block.targetParagraphIds.sublist(targetCut);
  if ((firstSource.isEmpty && firstTarget.isEmpty) ||
      (secondSource.isEmpty && secondTarget.isEmpty)) {
    return const ManualEditResult.fail('EMPTY_SPLIT_PART');
  }

  final next = <AlignmentBlock>[
    ...blocks.sublist(0, blockIndex),
    manualBlockFromIds(firstSource, firstTarget),
    manualBlockFromIds(secondSource, secondTarget),
    ...blocks.sublist(blockIndex + 1),
  ];
  final validation = validateManualLayout(
    sourceIds: sourceIds,
    targetIds: targetIds,
    blocks: [
      for (final item in next)
        ManualBlock(
          sourceParagraphIds: item.sourceParagraphIds,
          targetParagraphIds: item.targetParagraphIds,
        ),
    ],
  );
  if (!validation.isValid) {
    return ManualEditResult.fail(validation.error ?? 'MANUAL_LAYOUT_REJECTED');
  }
  return ManualEditResult.ok(next);
}

ManualEditResult mergeBlocks({
  required List<AlignmentBlock> blocks,
  required int firstIndex,
  required int count,
  required List<String> sourceIds,
  required List<String> targetIds,
}) {
  if (count < 2 || firstIndex < 0 || firstIndex + count > blocks.length) {
    return const ManualEditResult.fail('INVALID_MERGE');
  }
  final mergedSource = <String>[];
  final mergedTarget = <String>[];
  for (var i = firstIndex; i < firstIndex + count; i++) {
    mergedSource.addAll(blocks[i].sourceParagraphIds);
    mergedTarget.addAll(blocks[i].targetParagraphIds);
  }
  final next = <AlignmentBlock>[
    ...blocks.sublist(0, firstIndex),
    manualBlockFromIds(mergedSource, mergedTarget),
    ...blocks.sublist(firstIndex + count),
  ];
  final validation = validateManualLayout(
    sourceIds: sourceIds,
    targetIds: targetIds,
    blocks: [
      for (final item in next)
        ManualBlock(
          sourceParagraphIds: item.sourceParagraphIds,
          targetParagraphIds: item.targetParagraphIds,
        ),
    ],
  );
  if (!validation.isValid) {
    return ManualEditResult.fail(validation.error ?? 'MANUAL_LAYOUT_REJECTED');
  }
  return ManualEditResult.ok(next);
}

bool _isContiguous(List<String> sequence, List<String> ids) {
  if (ids.isEmpty) return true;
  final start = sequence.indexOf(ids.first);
  if (start < 0 || start + ids.length > sequence.length) return false;
  for (var i = 0; i < ids.length; i++) {
    if (sequence[start + i] != ids[i]) return false;
  }
  return true;
}

bool _listEquals(List<String> a, List<String> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

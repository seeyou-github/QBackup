/// 「同步不删除文件」策略（「我的 → 设置 → 同步」）。
///
/// 同步模式判定某个条目「目标端多余」时，默认不是真的删掉，而是把它挪进
/// 目标端同步根下的 [dirName] 目录：用户随时能翻出来手动删，误删也就不会
/// 变成不可恢复的事故。
///
/// 结构完全镜像被删的相对路径，便于一眼看出它原来在哪：
///
/// ```
/// 任务 A -> B
/// A/Txt/a.txt 没了   ->  B/.Delete/Txt/a.txt
/// A/Txt 整个没了     ->  B/.Delete/Txt        （整棵子树一起挪）
/// ```
///
/// [dirName] 在同步过程中被**恒定排除**（见 `ExcludeRuleEngine`），否则它
/// 自己会被当成「目标端多余」再删一遍，删进自己的垃圾箱里。
class SyncTrash {
  const SyncTrash._();

  /// 垃圾箱目录名，位于目标端同步根下，与被同步的目录同级。
  static const String dirName = '.Delete';

  /// 设置键：`true`（默认）= 移进垃圾箱，`false` = 真删。
  static const String settingKey = 'sync.keepDeleted';

  /// 出厂默认开：宁可留垃圾，也不让一次误删变成找不回来的事。
  static const bool defaultEnabled = true;

  /// 解析设置值：只认显式的 `false`，其余（缺失、脏值）都按默认开处理。
  static bool parse(String? raw) => raw?.trim().toLowerCase() != 'false';
}

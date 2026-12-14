import 'package:material_ui/material_ui.dart';

import '../../l10n/generated/app_localizations.dart';

/// 文件树的一个节点：目录只有子节点，文件挂一份载荷（状态、大小等由调用方定）。
class FileTreeNode<T> {
  FileTreeNode.dir(this.name, this.path) : data = null;

  FileTreeNode.file(this.name, this.path, T payload) : data = payload;

  final String name;

  /// 相对任务根的路径；根自己的路径是空串。
  final String path;

  /// 文件节点才有：这一行要显示的东西（状态、原始对象…）。
  final T? data;

  final Map<String, FileTreeNode<T>> children = {};

  bool get isFile => data != null;

  /// 目录在前、文件在后，同类按名字排——和资源管理器的习惯一致。
  List<FileTreeNode<T>> get sorted {
    final list = children.values.toList()
      ..sort((a, b) {
        if (a.isFile != b.isFile) return a.isFile ? 1 : -1;
        return a.name.compareTo(b.name);
      });
    return list;
  }
}

/// 把「相对路径 → 载荷」摊成一棵树（中间缺失的目录边建边下）。
///
/// 差异页的比对结果与进度页的运行明细都是「一串相对路径」，靠这个转成树；
/// 同一个路径出现两次时后者覆盖前者（一次运行里同一文件不会有两种动作）。
FileTreeNode<T> buildFileTree<T>(Map<String, T> byPath) {
  final root = FileTreeNode<T>.dir('', '');
  for (final entry in byPath.entries) {
    final segments = entry.key.split('/');
    var node = root;
    var prefix = '';
    for (var i = 0; i < segments.length - 1; i++) {
      prefix = prefix.isEmpty ? segments[i] : '$prefix/${segments[i]}';
      node = node.children[segments[i]] ??= FileTreeNode<T>.dir(
        segments[i],
        prefix,
      );
    }
    node.children[segments.last] = FileTreeNode<T>.file(
      segments.last,
      entry.key,
      entry.value,
    );
  }
  return root;
}

/// 摊平后的一行：节点 + 层级（决定缩进）。
typedef FileTreeLine<T> = ({FileTreeNode<T> node, int depth});

/// 按折叠状态摊平成一维行；[collapsed] 里的目录只留自己那一行。
List<FileTreeLine<T>> flattenFileTree<T>(
  FileTreeNode<T> root,
  Set<String> collapsed,
) {
  final out = <FileTreeLine<T>>[];
  void walk(FileTreeNode<T> node, int depth) {
    for (final child in node.sorted) {
      out.add((node: child, depth: depth));
      if (!child.isFile && !collapsed.contains(child.path)) {
        walk(child, depth + 1);
      }
    }
  }

  walk(root, 0);
  return out;
}

/// 文件树里「新增」用的绿：深色底上用浅一档，否则 shade700 压得太暗。
Color fileTreeAddedColor(ThemeData theme) => theme.brightness == Brightness.dark
    ? Colors.green.shade400
    : Colors.green.shade700;

/// 文件树的一行。
///
/// 目录行 = 折叠箭头 + 文件夹图标 + 名字；文件行 = 状态图标 + 名字 + 大小 +
/// 状态标签 + 可选的尾部（进度页用它放「成功 / 失败」的结果图标）。
///
/// 差异页与进度页「任务详情」共用这一行：两处的树形、缩进、增删改标签和删除线
/// 样式才不会各写一套、慢慢走偏。
class FileTreeRow extends StatelessWidget {
  const FileTreeRow({
    super.key,
    required this.name,
    required this.depth,
    required this.isDirectory,
    this.collapsed = false,
    this.onTap,
    this.icon,
    this.color,
    this.sizeText,
    this.tag,
    this.tagColor,
    this.strikethrough = false,
    this.trailing,
    this.tooltip,
  });

  final String name;

  /// 层级：每深一层缩进 18。
  final int depth;

  final bool isDirectory;

  /// 目录行是否收起（决定箭头方向）；文件行不用。
  final bool collapsed;

  /// 目录行的点击（折叠 / 展开）。
  final VoidCallback? onTap;

  /// 文件行的状态图标；目录行固定是文件夹。
  final IconData? icon;

  /// 文件行的强调色：状态图标、名字、标签都用它。
  final Color? color;

  /// 文件大小；为空时不占这一列。
  final String? sizeText;

  /// 行尾的状态标签（新增 / 修改 / 删除）。
  final String? tag;

  /// 行尾标签自己的颜色；为空时跟随 [color]（差异页一直是同色系）。
  ///
  /// 传输明细用得上：文件名叫「已上传」的绿色标签要绿，文件名还是常规色。
  final Color? tagColor;

  /// 删除项：名字加删除线。
  final bool strikethrough;

  /// 行尾额外内容（进度页的结果图标）。
  final Widget? trailing;

  /// 悬停提示：一行放不下的细节（修改时间、错误码…）塞这里。
  final String? tooltip;

  /// 缩进：每层 18，外加一个 [_leading] 让展开箭头与状态图标各自对齐。
  static const double _step = 18;
  static const double _leading = 22;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final indent = 12.0 + depth * _step;

    if (isDirectory) {
      return InkWell(
        onTap: onTap,
        child: Padding(
          padding: EdgeInsets.fromLTRB(indent, 7, 12, 7),
          child: Row(
            children: [
              Icon(
                collapsed ? Icons.chevron_right : Icons.expand_more,
                size: 20,
                color: scheme.onSurfaceVariant,
              ),
              const SizedBox(width: 2),
              Icon(Icons.folder_outlined, size: 18, color: scheme.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    final accent = color ?? scheme.onSurfaceVariant;
    final row = Padding(
      padding: EdgeInsets.fromLTRB(indent + _leading, 6, 12, 6),
      child: Row(
        children: [
          Icon(
            icon ?? Icons.insert_drive_file_outlined,
            size: 18,
            color: accent,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: accent,
                decoration: strikethrough ? TextDecoration.lineThrough : null,
                decorationColor: accent,
              ),
            ),
          ),
          if (sizeText != null) ...[
            const SizedBox(width: 12),
            Text(
              sizeText!,
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
          if (tag != null) ...[
            const SizedBox(width: 8),
            _FileTreeTag(label: tag!, color: tagColor ?? accent),
          ],
          if (trailing != null) ...[const SizedBox(width: 8), trailing!],
        ],
      ),
    );
    if (tooltip == null) return row;
    return Tooltip(message: tooltip!, child: row);
  }
}

/// 行尾的状态标签：浅色底 + 同色文字，和行内文件名同色系。
class _FileTreeTag extends StatelessWidget {
  const _FileTreeTag({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: color.withAlpha(31),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(color: color),
      ),
    );
  }
}

/// 文件树类列表的「加载更多」行。
///
/// 变动文件动辄上万条，一次摊出来既没人看得完、滚动条也失去意义；差异页、
/// 压缩详情页的展开区都按页放行，按钮样式统一收在这里，免得三处各写一个。
class FileTreeLoadMoreRow extends StatelessWidget {
  const FileTreeLoadMoreRow({
    super.key,
    required this.remaining,
    required this.onPressed,
    this.indent = 12,
    this.background,
    this.bottomPadding = 6,
  });

  /// 还剩多少行没放出来。
  final int remaining;

  final VoidCallback onPressed;

  /// 左侧缩进：跟所在块的内容对齐（树里 12、展开区 56、产物分组 42）。
  final double indent;

  /// 整行底色：展开区要跟着那一块的底色走，否则中间会露出一条白。
  final Color? background;

  final double bottomPadding;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    // 按钮靠左，但整行都是「点这里加载」的暗示；让整行都能点，点击测试与
    // 鼠标操作才不会落在按钮右边的空白上白点一次。按钮自身仍保留，语义与
    // 键盘焦点都不丢。
    return GestureDetector(
      onTap: onPressed,
      child: Container(
        color: background,
        padding: EdgeInsets.fromLTRB(indent, 0, 12, bottomPadding),
        child: Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            icon: const Icon(Icons.expand_more, size: 18),
            label: Text(l10n.compressLoadMore(remaining)),
            onPressed: onPressed,
          ),
        ),
      ),
    );
  }
}

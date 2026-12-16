# dsh-Go Custom Lite 维护指南

本分支（`custom/lite`）在不删除上游源码目录的前提下，通过**编译期常量 Tree-Shaking + 可重复执行的构建脚本**实现以下定制：

1. **彻底裁掉 DSBot**（`DSH_ENABLE_BOTS=false`）
2. **彻底裁掉 3D 庭院 / 鲸屿**（`DSH_ENABLE_WHALE_ISLAND=false` + 从 `pubspec.yaml` 剔除 `assets/whale_island/*` 和 `WhaleIsland*` 字体）
3. **彻底裁掉跨设备伴侣社交**（门廊 / 串门 / 盲信箱 / 海洋脉冲 / 邀请链接，`DSH_ENABLE_COMPANION_SOCIAL=false`）
4. **Companion 文案中性化**：将伴侣相关中文文案中的「她」替换为「你的伙伴 / 伙伴」，改写点击/抚摸/拥抱/摇晃等互动句子为中性风格，并替换默认人设与语音语气 Prompt。

---

## 日常如何低冲突跟进上游新版本

分支保持极简的三层提交结构：
- **Commit 1（极薄开关层）**：`app/lib/custom/custom_flags.dart` + 少量入口 `if (CustomFlags.enable...)` 保护。
- **Commit 2（工具与 CI）**：`custom/*.py` + `.github/workflows/build-custom-apk.yml`。
- **Commit 3（自动生成层）**：由 `python3 custom/apply_all.py` 自动改写的 `.arb`、`l10n/gen/`、`pubspec.yaml` 与 3 处 Dart Prompt。

上游发布新版本（例如 `v2.1.0`）时：

```bash
# 1. 拉取上游新 tag
git fetch upstream --tags

# 2. 只把 Commit 1 和 Commit 2 rebase 到新 tag（跳过 Commit 3，完全避免 .arb / pubspec.yaml 冲突）
git rebase --onto v2.1.0 <commit-2-parent> custom/lite
# 或直接：先 reset 掉最后一个自动生成 commit，再 git rebase v2.1.0

# 3. 重新一键生成中性文案、l10n 和精简 pubspec.yaml
python3 custom/apply_all.py

# 4. 提交并推到你的 Fork，然后在 GitHub Actions 点 Run workflow 出包
```

---

## GitHub Actions 云端自动签名打包配置

工作流文件位于 `.github/workflows/build-custom-apk.yml`（跑在免费的 `ubuntu-latest` 上）。

为了以后手机可以**直接覆盖安装不丢数据**，在你的 Fork 仓库 `Settings -> Secrets and variables -> Actions` 里配置 4 个 Secrets（只需配一次）：

- `ANDROID_KEYSTORE_BASE64`：你的 `.jks` 签名文件做 base64 编码后的文本
- `ANDROID_KEYSTORE_PASSWORD`：keystore 密码
- `ANDROID_KEY_ALIAS`：key alias
- `ANDROID_KEY_PASSWORD`：key 密码

配置好后，在 GitHub 仓库的 **Actions → Build Custom Lite APK → Run workflow** 点击运行即可产出签名好的 `dsh-go-<version>-arm64.apk`。

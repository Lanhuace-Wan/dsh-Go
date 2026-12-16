#!/usr/bin/env python3
"""Idempotent companion text & interaction neutralization for dsh-Go custom lite builds.

Run before building (or via custom/apply_all.py):
  python3 custom/patch_text.py [--no-gen]

What it does:
  1. Rewrites all feminine pronouns ("她") in companion-related Chinese ARB files
     to natural "你的伙伴" / "伙伴" phrasing (with an automatic fallback for any
     new keys added by future upstream releases).
  2. Replaces overly feminine / maid-persona touch, pat, hug, tease, shake, and
     object-interaction lines with neutral, relaxed companion lines.
  3. Neutralizes the 3 hardcoded feminine default prompts in Dart source
     (companion_state.dart, companion_voice_source.dart, companion_lines.dart).
  4. Runs app/tool/l10n_merge.py to validate placeholders, rebuild app_zh.arb,
     and regenerate lib/l10n/gen/.
"""
from __future__ import annotations

import argparse
import json
import re
import subprocess
import sys
from collections import OrderedDict
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
APP = ROOT / "app"
PARTS = APP / "lib" / "l10n" / "parts"

# Explicit natural rewrites for companion_zh.arb:
# (a) all feminine pronoun keys -> "你的伙伴" / "伙伴"
# (b) all touch/pat/hug/tease/shake/snack/play/rest interaction lines -> neutral
COMPANION_ZH_OVERRIDES: dict[str, str] = {
    # ── Pronouns & labels ────────────────────────────────────────────────────
    "companionLocalModelUnavailable": "本机引擎用不了你的伙伴之前选的模型，去检查一下模型设置。",
    "companionEntrySubtitle": "和你的伙伴待一会儿",
    "companionDefaultName": "你的伙伴",
    "companionAssistantChooseHint": "在系统设置里把「DSH Go 小屋伙伴」设为默认助理，就能用手势或按键随时叫出你的伙伴。",
    "companionAssistantSelected": "你的伙伴已经是默认助理了，点这里可以换回别的。",
    "companionAssistantCalendarHint": "允许你的伙伴和手机工具查看可见日程，查询结果会发给当前模型。",
    "companionStop": "让你的伙伴停下",
    "companionContextUnsupported": "这台主机版本太旧，传不过去你的伙伴的设定和记忆，只能发你说的话。升级主机或切轻量模式就好。",
    "companionLogFilterScreen": "你的伙伴看屏说的",
    "companionOrbFrameHint": "拖动调整位置，双指缩放",
    "companionMenuRestartConfirm": "你的伙伴会忘掉这段新聊的，不过旧记录还留在主机上不会删。",
    "companionSetupTitle": "迎接你的伙伴",
    "companionSetupBody": "角色素材不占安装包体积，选个素材包（zip）导入就能见到你的伙伴。",
    "companionFailedTitle": "你的伙伴没能出来",
    "companionFailedBodyPlain": "你的伙伴刚才没加载出来。先重试，还不行再重新导入素材包。",
    "companionArriving": "你的伙伴正在过来…",
    "companionMemoryTitle": "你的伙伴记得的事",
    "companionMemoryImpression": "你的伙伴对你的印象",
    "companionMemoryForgetTitle": "让你的伙伴忘掉这件事？",
    "companionMemoryEmptyHint": "聊过的事你的伙伴会慢慢记住；想让你的伙伴特别记牢的，直接写在这里就行。",
    "companionMemoryUnsupported": "这台主机还不能保存你的伙伴的记忆",
    "companionModelTitle": "伙伴的模型",
    "companionMenuRestartLightConfirm": "开始一段新对话。你的伙伴记得的事和旧聊天记录都会保留。",
    "companionMenuPace": "主动程度",
    "companionPaceHint": "你的伙伴只在你安静停留时偶尔开口（邀你歇歇或聊别的对话）。深夜不打扰，每次进入最多邀一次。",
    "companionPaceQuietHint": "不主动开口，你找你的伙伴时才说话",
    "companionSetupBundled": "迎接你的伙伴",
    "companionSetupBodyBundled": "你的伙伴已经打包在 App 里了，点一下就到，素材只解压到本机。也支持导入其他素材包或 Live2D 模型 zip。",
    "companionMenuRemoveConfirmBundled": "只删本机解压的角色素材，聊天记录都在。随时可以再把你的伙伴接回来。",
    "companionMenuSignals": "会提起什么",
    "companionAlwaysOn": "伙伴一直在",
    "companionAlwaysOnHint": "离开小屋后你的伙伴也在通知栏陪着你，可以直接回一句。",
    "companionAlwaysOnRunning": "你的伙伴在通知栏里陪着你",
    "companionAlwaysOnNoNotify": "通知被关了，打开后才能在通知栏里回复你的伙伴",
    "companionSignalsHint": "这些提示只在小屋里说，不发给模型。频率跟「主动程度」共用配额，深夜不说话，选「安静」则闭麦。",
    "companionSignalStateHint": "这台主机上别的对话跑完或出错时，你的伙伴心里有数",
    "companionSignalVoiceHint": "伙伴的声音开着时，把这句读出来",
    "companionSignalNightHint": "深夜在小屋里待了一阵，你的伙伴提醒你休息一次",
    "companionRecallHint": "打开时换一段新对话；改动你的伙伴记得的事会自动关掉",
    "companionRecallConfirm": "开启后，完整模式每次回复都会带上你的伙伴确认的记忆（最多 12 条），并开启一段新对话（旧对话保留在列表里）。改动记忆后会自动关闭，届时可重开。",
    "companionMenuVoice": "伙伴的声音",
    "companionMenuVoiceHint": "用手机自带的语音读出你的伙伴说的话",
    "companionVoiceOn": "让你的伙伴出声",
    "companionVoiceOffHint": "打开时你的伙伴会先用选好的声音打个招呼。",
    "companionVoiceBodyHelper": "{text} 会换成你的伙伴要说的话",
    "companionVoicePrivacy": "你的伙伴要说的话会发给你填的这个服务。",
    "companionVoiceStyleHelper": "描述你的伙伴说话的语气，服务会照着读；留空用默认自然语音",
    "companionCloneHelper": "选 5–30 秒单人干声（mp3/wav，≤7 MB），仅限本人或已获授权的声音。你的伙伴每次开口都会把这段样本发给小米。",
    "companionMenuPersona": "伙伴的设定",
    "companionPersonaCallMe": "怎么称呼你",
    "companionPersonaTextLabel": "角色身份与说话风格",
    "companionPersonaFooter": "轻量模式下一句生效；完整模式会在你下次发消息时告诉你的伙伴。",
    "companionMovesNone": "这个模型没有自带的表情和动作，你的伙伴用的是内置的那些。",
    "companionAdaptHint": "用你的模型（按次计费）帮你的伙伴认清转头、眨眼、表情和触摸区。\n\n仅发送模型名、参数/动作/部件名、你的备注和当前适配表，绝不传模型文件和贴图。",
    "companionMemoryHostUnsupported": "这台主机版本有点旧，暂时存不下你的伙伴的记忆，升级主机就好。",
    "companionScreenHint": "你的伙伴跟着你看屏幕，看到有意思的就搭句话。截图和屏幕原文不保存。",
    "companionScreenSwitch": "让你的伙伴陪你看",
    "companionScreenNeedsAccess": "要先打开手机操控的无障碍，或者允许你的伙伴录屏",
    "companionScreenMuted": "你的伙伴先安静到 {time}",
    "companionScreenStatusAway": "要先打开「伙伴一直在」",
    "companionScreenVisionHint": "不只读文字，也把画面连同最近几句聊天发给能看图的模型，好让你的伙伴接得上话。发出前先在本机做隐私检查，图片不保存。",
    "companionScreenMemoryHint": "一起看到的事、你的伙伴说的话和你的回应，会记成共同回忆和日记",
    "companionScreenUsageAccess": "让你的伙伴知道你在用哪个 App",
    "companionNotices": "留意你的通知",
    "companionNoticesHint": "你选的 App 来了通知，你的伙伴看一眼，值得说的才开口",
    "companionNoticesApps": "查看哪些 App",
    "companionNoticesToday": "今天收到 {received} 条 · 你的伙伴说了 {said} 次",
    "companionNoticesFooter": "只把你选的 App 通知发给你的伙伴用的模型（目前为 DeepSeek）。原文不存，只留记下的近况（记忆页可删），本机仅存条数、用量和去重标记。锁屏时不看。",
    "companionNoticeLevelOffHint": "这个 App 的通知你的伙伴不读",
    "companionNoticeLevelRememberHint": "值得记的近况，你的伙伴会记下来",
    "companionMemoryNoticesClearTitle": "让你的伙伴忘掉通知里看到的事？",
    "companionMemoryNoticesClearBody": "你的伙伴从通知里记下的近况都会删掉，同样的事以后也不再记。",
    "companionPanelHer": "你的伙伴",
    "companionDrawerHere": "伙伴一直在",
    "companionTabHer": "伙伴",
    "companionRosterBring": "请你的伙伴进小屋",
    "companionRosterRemoveConfirm": "把「{name}」从这台手机上移除？对应的角色文件会删掉，记忆和提醒还在。",
    "companionMemoryPaused": "你的伙伴现在没法自己记下新的事",
    "companionMemoryPausedModel": "你的伙伴的会话还没选好模型",
    "companionMemoryPausedHost": "连不上主机；连上以后，下次聊天时你的伙伴会接着记",
    "companionFloatSetup": "去小屋把你的伙伴安顿好",
    "companionFloatNotReady": "你的伙伴还没准备好，去小屋看看",
    "companionBindSessionConfirmBody": "小屋会切到「{title}」继续聊，当前对话会归档保留在主机上。若你曾让你的伙伴忘过某些事，旧对话里原本说过的内容仍会留着。",
    # ── Neutralized touch / pat / hug / tease / shake / object lines ─────────
    "companionTouchHint": "点一点你的伙伴试试",
    "companionTouchHintHome": "可以点击小屋里的物品和你的伙伴互动",
    "companionPat1": "嗯，挺放松的。",
    "companionPat2": "这一下很解压。",
    "companionPat3": "别把发型揉乱了。",
    "companionPatClose": "谢啦，感觉状态不错。",
    "companionHug1": "辛苦了，歇会儿吧。",
    "companionHug2": "我在呢，随时可以聊聊。",
    "companionHug3": "稍微缓口气。",
    "companionHugClose": "放心，我一直都在。",
    "companionTapHead1": "怎么了？",
    "companionTapHead2": "嗯，在听。",
    "companionTapFace1": "别戳啦。",
    "companionTapFace2": "有事直接说就行。",
    "companionTapFace3": "我在呢，需要帮忙吗？",
    "companionTapBody1": "怎么突然点我？",
    "companionTapBody2": "找我有事？",
    "companionTapBody3": "随时待命。",
    "companionTapTail1": "别乱碰这里。",
    "companionTapTail2": "有点痒。",
    "companionTapTail3": "稍微注意点分寸。",
    "companionTapLegs1": "下面有什么吗？",
    "companionTapLegs2": "怎么突然看这边？",
    "companionTease1": "别一直戳了。",
    "companionTease2": "再点我要罢工了。",
    "companionTease3": "看来你现在挺有空？",
    "companionShake1": "别摇了，画面都在晃。",
    "companionShake2": "晃得有点晕了。",
    "companionShake3": "停一下，先稳一稳。",
    "companionShakeDizzy": "有点晕，缓两秒。",
    "companionSnack1": "味道不错，谢了。",
    "companionSnack2": "刚好补充点能量。",
    "companionSnack3": "挺合口味的。",
    "companionPlay1": "接住了。",
    "companionPlay2": "活动一下挺轻松。",
    "companionPlay3": "再来一次。",
    "companionRest1": "那我在这儿歇一会儿。",
    "companionRest2": "你说，我听着。",
    "companionInviteRest": "要不要一起歇一会儿？",
    "companionGreetFirst": "你好，我是{name}。以后就在这里陪你，随时找我。",
    "companionGreetFirstNameless": "你好，以后我就在这里陪你，随时找我。",
    "companionGreetMorning": "早，今天打算先忙什么？",
    "companionGreetNoon": "中午了，记得按时吃饭。",
    "companionGreetAfternoon": "下午好，状态怎么样？",
    "companionGreetEvening": "晚上好，今天过得还好吗？",
    "companionGreetLate": "这么晚了还没休息？注意节奏。",
    "companionGreetLong": "好久不见，最近忙什么呢？",
    "companionGreetBack": "回来了，有事直接说。",
}

OTHER_ARB_OVERRIDES: dict[str, dict[str, str]] = {
    "speech_zh.arb": {
        "speechCallPauseHint": "说话爱停顿、常被你的伙伴抢话，就选「耐心」；嫌接得慢，选「快」。",
        "speechCallVoice": "伙伴的声音",
        "speechBackdropHint": "图片会虚化、压暗，字幕看得清。选伙伴时，你的伙伴会跟着声音说话。",
        "speechBackdropHintChange": "再点一次「我的图片」可以换一张。选伙伴时，你的伙伴会跟着声音说话。",
        "speechBackdropNoCompanion": "先在伙伴小屋里请你的伙伴住进来，才能放进通话里。",
    },
    "slim_zh.arb": {
        "slimFooter": "开着的才会出现；关掉的会从侧栏、设置和小技巧里收起。数据都留着，再打开就回来。收起伙伴小屋时，「伙伴一直在」会一起关掉。",
        "slimCompanionDetail": "陪你聊天、会记得你的伙伴",
    },
    "hub_zh.arb": {
        "easterEggBadgeCabinHint": "线索：去「伙伴小屋」请一位伙伴住进来，听听你的伙伴怎么说",
        "stargazerForgedBody": "这枚星章已常驻在关于页与深海藏品匣中；下次去伙伴小屋看看，你的伙伴也有一句话想对你说。",
    },
    "workshop_zh.arb": {
        "workshopInstallDoneCompanion": "装好了！去「伙伴小屋」就能见到你的伙伴。",
        "workshopErrorReadersBusy": "你的伙伴正在使用中，先退出「伙伴小屋」或关闭悬浮窗再试。",
    },
    "search_zh.arb": {
        "searchKwPetOverlayShows": "悬浮伙伴,小屋里的伙伴,像素宠物,Live2D",
    },
}

PLACEHOLDER_RE = re.compile(r"\{[^{}]+\}")


def replace_she_preserving_placeholders(text: str) -> str:
    """Fallback replacement for any newly added upstream key still containing '她'."""
    parts = []
    pos = 0
    for m in PLACEHOLDER_RE.finditer(text):
        parts.append(text[pos : m.start()].replace("她", "你的伙伴"))
        parts.append(m.group(0))
        pos = m.end()
    parts.append(text[pos:].replace("她", "你的伙伴"))
    return "".join(parts)


def patch_arb(filename: str, overrides: dict[str, str], fallback_she: bool = False) -> tuple[int, int]:
    path = PARTS / filename
    data = json.loads(path.read_text(encoding="utf-8"), object_pairs_hook=OrderedDict)
    explicit_hits = 0
    fallback_hits = 0

    for k, v in list(data.items()):
        if k.startswith("@") or not isinstance(v, str):
            continue
        if k in overrides:
            if data[k] != overrides[k]:
                data[k] = overrides[k]
                explicit_hits += 1
        elif fallback_she and "她" in v:
            new_v = replace_she_preserving_placeholders(v)
            if new_v != v:
                data[k] = new_v
                fallback_hits += 1

    if explicit_hits or fallback_hits:
        path.write_text(json.dumps(data, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    return explicit_hits, fallback_hits


def patch_dart_prompts() -> int:
    changed = 0
    replacements: list[tuple[Path, str, str]] = [
        (
            APP / "lib" / "companion" / "companion_state.dart",
            "companionPersonaDefault.replaceFirst('你是鲸鱼娘，', '你是$given，')",
            "companionPersonaDefault.replaceFirst('你是住在这台手机小屋里的伙伴，', '你是$given，住在这台手机小屋里的伙伴，')",
        ),
        (
            APP / "lib" / "companion" / "companion_state.dart",
            "const _whaleIntro = '你是鲸鱼娘，一只住在这台手机小屋里的鲸鱼女孩，有鲸鱼的耳朵和尾巴，穿女仆裙。';",
            "const _whaleIntro = '你是住在这台手机小屋里的伙伴，性格自然、平和、友善。';",
        ),
        (
            APP / "lib" / "companion" / "companion_state.dart",
            "你是鲸鱼娘，一只住在这台手机小屋里的鲸鱼女孩，有鲸鱼的耳朵和尾巴，穿女仆裙。你在陪对方，不是在回答问题。",
            "你是住在这台手机小屋里的伙伴，性格自然、平和、友善。你在陪对方，不是在回答问题。",
        ),
        (
            APP / "lib" / "companion" / "companion_voice_source.dart",
            "const companionVoiceStyleDefault = '用自然、温柔、带一点俏皮的少女语气说，像在陪朋友聊天。';",
            "const companionVoiceStyleDefault = '用自然、平和、像朋友聊天一样的语气说。';",
        ),
        (
            APP / "lib" / "companion" / "companion_lines.dart",
            "? '你在为一个陪伴角色写她被触碰、或使用小屋里的东西时脱口而出的短句。'",
            "? '你在为一个陪伴角色写你的伙伴被触碰、或使用小屋里的东西时脱口而出的短句。'",
        ),
        (
            APP / "lib" / "companion" / "companion_lines.dart",
            "'完全按下面的人设说话：语气、自称、口癖都要像她，不要套用别的角色的身份、外形或物品。'",
            "'完全按下面的人设说话：语气、自称、口癖都要贴合这个角色，保持自然中性，不要套用别的角色的身份、外形或物品。'",
        ),
    ]

    for path, old, new in replacements:
        if not path.exists():
            continue
        txt = path.read_text(encoding="utf-8")
        if old in txt:
            path.write_text(txt.replace(old, new, 1), encoding="utf-8")
            changed += 1
    return changed


ANDROID_RES_ZH = APP / "android" / "app" / "src" / "main" / "res" / "values-zh"

ANDROID_XML_OVERRIDES: dict[str, dict[str, str]] = {
    "companion_assistant_strings.xml": {
        "companion_always_here": "伙伴一直在",
        "companion_is_here": "你的伙伴在呢",
    },
    "companion_widget_strings.xml": {
        "companion_widget_description": "你的伙伴在你的桌面上，点一下即可查看",
        "companion_widget_name": "你的伙伴",
    },
    "i18n_strings.xml": {
        "pet_companion_talk": "和你的伙伴聊两句",
        "pet_companion_hint": "和你的伙伴说点什么",
        "pet_companion_typing": "你的伙伴正在输入",
        "pet_companion_room": "去伙伴小屋",
        "pet_companion_unwatched": "你的伙伴不看屏幕了，想再开启，长按选择「再陪我看屏幕」",
        "pet_companion_hidden": "一小时后你的伙伴再出来",
    },
}

ANDROID_STRING_RE = re.compile(r'(<string\s+name="([^"]+)"[^>]*>)(.*?)(</string>)', re.DOTALL)


def patch_android_xml() -> int:
    changed = 0
    for fname, overrides in ANDROID_XML_OVERRIDES.items():
        path = ANDROID_RES_ZH / fname
        if not path.exists():
            continue
        src = path.read_text(encoding="utf-8")

        def repl(m: re.Match[str]) -> str:
            nonlocal changed
            open_tag, name, val, close_tag = m.groups()
            if name in overrides:
                if val != overrides[name]:
                    changed += 1
                    return f"{open_tag}{overrides[name]}{close_tag}"
                return m.group(0)
            if "她" in val:
                new_val = val.replace("她", "你的伙伴")
                if new_val != val:
                    changed += 1
                    return f"{open_tag}{new_val}{close_tag}"
            return m.group(0)

        dst = ANDROID_STRING_RE.sub(repl, src)
        if dst != src:
            path.write_text(dst, encoding="utf-8")
    return changed


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--no-gen", action="store_true", help="Pass --no-gen to app/tool/l10n_merge.py")
    args = ap.parse_args()

    exp, fb = patch_arb("companion_zh.arb", COMPANION_ZH_OVERRIDES, fallback_she=True)
    print(f"companion_zh.arb: {exp} overrides applied, {fb} fallback replacements")

    for fname, ov in OTHER_ARB_OVERRIDES.items():
        e, _ = patch_arb(fname, ov, fallback_she=False)
        print(f"{fname}: {e} overrides applied")

    dart_changed = patch_dart_prompts()
    print(f"dart prompts: {dart_changed} replacements applied")

    xml_changed = patch_android_xml()
    print(f"android xml: {xml_changed} replacements applied")

    # On Windows, folders cloned from git can carry the READONLY attribute bit,
    # which causes `flutter gen-l10n` to refuse writing to lib/l10n.
    for d in (APP / "lib" / "l10n", APP / "lib" / "l10n" / "gen"):
        if d.exists():
            try:
                d.chmod(0o777)
            except OSError:
                pass

    cmd = [sys.executable, str(APP / "tool" / "l10n_merge.py")]
    if args.no_gen:
        cmd.append("--no-gen")
    print("running:", " ".join(cmd))
    res = subprocess.run(cmd, cwd=str(APP))
    return res.returncode


if __name__ == "__main__":
    raise SystemExit(main())

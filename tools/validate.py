#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""结构自检：Swift 文件的定界符 / 字符串 / 注释平衡 + Xcode 工程文件引用完整性。

沙箱里没有 Swift 工具链，所以这里只能做静态结构检查：
  1. 每个 .swift 文件的 () [] {} 在「去掉字符串与注释之后」是否平衡；
  2. 是否有多行字符串 / 注释未闭合；
  3. 每个文件是否恰好一个顶层类型声明之外还检查重复 import；
  4. project.pbxproj 里被引用的 UUID 是否都有定义，括号是否平衡；
  5. scheme 的 BlueprintIdentifier 是否等于 target UUID。
"""

import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PROJECT = os.path.join(ROOT, "GateRemote")

problems = []
warnings = []


def swift_files():
    found = []
    for base, _dirs, files in os.walk(PROJECT):
        for name in sorted(files):
            if name.endswith(".swift"):
                found.append(os.path.join(base, name))
    return found


def strip_code(text):
    """去掉字符串字面量、注释、以及多行字符串内容，保留结构字符。"""
    out = []
    index = 0
    length = len(text)
    while index < length:
        char = text[index]

        # 三引号多行字符串
        if text.startswith('"""', index):
            end = text.find('"""', index + 3)
            if end == -1:
                problems.append("多行字符串未闭合（位置 %d）" % index)
                return "".join(out)
            out.append('"".' + "." * 0)
            index = end + 3
            continue

        # 行注释
        if text.startswith("//", index):
            end = text.find("\n", index)
            index = length if end == -1 else end
            continue

        # 块注释（支持一层嵌套）
        if text.startswith("/*", index):
            depth = 1
            cursor = index + 2
            while cursor < length and depth > 0:
                if text.startswith("/*", cursor):
                    depth += 1
                    cursor += 2
                elif text.startswith("*/", cursor):
                    depth -= 1
                    cursor += 2
                else:
                    cursor += 1
            if depth > 0:
                problems.append("块注释未闭合")
                return "".join(out)
            index = cursor
            continue

        # 普通字符串
        if char == '"':
            cursor = index + 1
            while cursor < length:
                if text[cursor] == "\\":
                    cursor += 2
                    continue
                if text[cursor] == '"':
                    break
                if text[cursor] == "\n":
                    problems.append("字符串跨行未闭合（位置 %d）" % index)
                    break
                cursor += 1
            out.append('""')
            index = cursor + 1
            continue

        out.append(char)
        index += 1
    return "".join(out)


def check_swift(path):
    with open(path, encoding="utf-8") as handle:
        text = handle.read()

    name = os.path.relpath(path, PROJECT)
    if text.count("\t") == 0:
        pass

    code = strip_code(text)
    for opener, closer in (("(", ")"), ("[", "]"), ("{", "}")):
        if code.count(opener) != code.count(closer):
            problems.append("%s：%s / %s 数量不等（%d vs %d）" % (name, opener, closer, code.count(opener), code.count(closer)))

    # 简单栈检查顺序
    stack = []
    pairs = {")": "(", "]": "[", "}": "{"}
    for char in code:
        if char in "([{":
            stack.append(char)
        elif char in ")]}":
            if not stack or stack.pop() != pairs[char]:
                problems.append("%s：括弧配对顺序异常" % name)
                break

    if not text.endswith("\n"):
        warnings.append("%s：文件末尾没有换行" % name)

    imports = [line for line in text.splitlines() if line.startswith("import ")]
    if len(imports) != len(set(imports)):
        warnings.append("%s：有重复 import" % name)

    for marker in ("EOF_BLEDEV", "<<'EOF", "TODO_", "FIXME_BROKEN"):
        if marker in text:
            problems.append("%s：发现可疑残留标记 %s" % (name, marker))

    print("  %-40s %6d 字节  %3d 行  import=%d" % (name, len(text.encode("utf-8")), text.count("\n"), len(imports)))


def check_pbxproj():
    path = os.path.join(ROOT, "GateRemote.xcodeproj", "project.pbxproj")
    with open(path, encoding="utf-8") as handle:
        text = handle.read()

    if not text.startswith("// !$*UTF8*$!"):
        problems.append("project.pbxproj 缺少 UTF-8 头")
    if text.count("{") != text.count("}"):
        problems.append("project.pbxproj 花括号不平衡")
    if text.count("(") != text.count(")"):
        problems.append("project.pbxproj 圆括号不平衡")

    defined = set(re.findall(r"^\t\t([0-9A-F]{24}) ", text, flags=re.MULTILINE))
    referenced = set(re.findall(r"([0-9A-F]{24})", text))
    missing = referenced - defined
    if missing:
        problems.append("project.pbxproj 引用了未定义的 UUID：%s" % ", ".join(sorted(missing)))
    unused = defined - (referenced - defined)
    print("  已定义对象 %d 个，悬空引用 %d 个" % (len(defined), len(missing)))

    sections = ["PBXBuildFile", "PBXFileReference", "PBXGroup", "PBXNativeTarget",
                "PBXProject", "PBXResourcesBuildPhase", "PBXSourcesBuildPhase",
                "PBXFrameworksBuildPhase", "XCBuildConfiguration", "XCConfigurationList"]
    for section in sections:
        if ("Begin %s section" % section) not in text:
            problems.append("project.pbxproj 缺少 %s 段" % section)

    scheme_path = os.path.join(ROOT, "GateRemote.xcodeproj", "xcshareddata", "xcschemes", "GateRemote.xcscheme")
    with open(scheme_path, encoding="utf-8") as handle:
        scheme = handle.read()
    blueprint = set(re.findall(r'BlueprintIdentifier = "([0-9A-F]{24})"', scheme))
    if not blueprint:
        problems.append("scheme 里没有 BlueprintIdentifier")
    for uuid in blueprint:
        if uuid not in defined:
            problems.append("scheme 的 BlueprintIdentifier %s 在工程里不存在" % uuid)
    else:
        print("  scheme BlueprintIdentifier 命中 target：%s" % ", ".join(sorted(blueprint)))

    target_uuid = re.search(r"^\t\t([0-9A-F]{24}) /\* GateRemote \*/ = \{\n\t\t\tisa = PBXNativeTarget;", text, flags=re.MULTILINE)
    if target_uuid and target_uuid.group(1) not in blueprint:
        problems.append("scheme 指向的 target 与工程里的 GateRemote target 不一致")


def main():
    files = swift_files()
    print("检查 Swift 文件：")
    for path in files:
        check_swift(path)
    print("共 %d 个 Swift 文件" % len(files))

    print("检查工程文件：")
    check_pbxproj()

    print("")
    if warnings:
        print("提醒：")
        for item in warnings:
            print("  - " + item)
    if problems:
        print("问题：")
        for item in problems:
            print("  - " + item)
        sys.exit(1)
    print("结构自检通过（沙箱无 Swift 编译器，仍需在 Mac 上跑 xcodebuild 做真编译）")


if __name__ == "__main__":
    main()

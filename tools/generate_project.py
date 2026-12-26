#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""生成 GateRemote.xcodeproj/project.pbxproj、共享 scheme 和 project.yml（XcodeGen 兜底）。

用法：
    python3 tools/generate_project.py

说明：本脚本只按固定的文件清单生成工程文件，运行前会检查每个 Swift 文件是否存在；
      UUID 用 sha1 派生，保证同一份清单位置稳定（重复运行结果一致）。
"""

import hashlib
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PROJECT_NAME = "GateRemote"
BUNDLE_ID = "com.dazha.gateremote"
DEPLOYMENT_TARGET = "16.0"

# 根目录下直接属于 GateRemote 组的文件
ROOT_SOURCES = ["GateRemoteApp.swift"]

# 子目录 → 文件清单
GROUP_SOURCES = [
    ("Core", [
        "Hex.swift",
        "RssiTracker.swift",
        "Keychain.swift",
        "SignalIdentifier.swift",
        "SimulationSource.swift",
    ]),
    ("Models", [
        "BleDevice.swift",
        "TargetProfile.swift",
        "CommandSpec.swift",
        "Configs.swift",
    ]),
    ("BLE", [
        "GattRow.swift",
        "GateModel.swift",
        "TrialWriteWizard.swift",
    ]),
    ("Store", [
        "LogBus.swift",
        "PrefsStore.swift",
    ]),
    ("AI", [
        "AiModels.swift",
        "AiClient.swift",
        "AiContextBuilder.swift",
        "AiChatModel.swift",
    ]),
    ("UI", [
        "Components.swift",
        "RootView.swift",
        "HomeView.swift",
        "ConsoleView.swift",
        "SignalView.swift",
        "DebugView.swift",
        "SmartView.swift",
        "LogView.swift",
        "AiChatView.swift",
        "EnumWizardView.swift",
        "TrialWriteView.swift",
    ]),
]

# 额外资源（相对 GateRemote/）
EXTRA_RESOURCES = [
    ("Assets.xcassets", "folder.assetcatalog"),
]

# 不参与编译但要在工程里看到的文件（相对 GateRemote/）
PLAIN_FILES = [
    ("Info.plist", "text.plist.xml"),
]


def uid(*parts):
    return hashlib.sha1("|".join(parts).encode("utf-8")).hexdigest().upper()[:24]


def check_sources():
    missing = []
    for name in ROOT_SOURCES:
        path = os.path.join(ROOT, PROJECT_NAME, name)
        if not os.path.isfile(path):
            missing.append(path)
    for group, files in GROUP_SOURCES:
        for name in files:
            path = os.path.join(ROOT, PROJECT_NAME, group, name)
            if not os.path.isfile(path):
                missing.append(path)
    for name, _ in EXTRA_RESOURCES + PLAIN_FILES:
        path = os.path.join(ROOT, PROJECT_NAME, name)
        if not os.path.exists(path):
            missing.append(path)
    if missing:
        print("缺少以下文件，先补齐再生成工程：")
        for path in missing:
            print("  - " + path)
        sys.exit(1)


def build_pbxproj():
    u_project = uid("project")
    u_target = uid("target", PROJECT_NAME)
    u_main_group = uid("group", "main")
    u_products_group = uid("group", "Products")
    u_app_group = uid("group", PROJECT_NAME)
    u_product_ref = uid("product", PROJECT_NAME)
    u_sources_phase = uid("phase", "sources")
    u_frameworks_phase = uid("phase", "frameworks")
    u_resources_phase = uid("phase", "resources")
    u_project_cfg_list = uid("cfglist", "project")
    u_target_cfg_list = uid("cfglist", "target")
    u_project_debug = uid("cfg", "project", "debug")
    u_project_release = uid("cfg", "project", "release")
    u_target_debug = uid("cfg", "target", "debug")
    u_target_release = uid("cfg", "target", "release")

    # 文件引用 / 编译条目
    src_entries = []      # (group_key, filename, ref_uuid, build_uuid)
    for name in ROOT_SOURCES:
        src_entries.append(("", name, uid("ref", name), uid("build", name)))
    for group, files in GROUP_SOURCES:
        for name in files:
            key = group + "/" + name
            src_entries.append((group, name, uid("ref", key), uid("build", key)))

    resource_entries = []
    for name, kind in EXTRA_RESOURCES:
        resource_entries.append((name, uid("ref", name), uid("build", "res", name), kind))

    plain_entries = []
    for name, kind in PLAIN_FILES:
        plain_entries.append((name, uid("ref", name), kind))

    out = []
    out.append("// !$*UTF8*$!")
    out.append("{")
    out.append("\tarchiveVersion = 1;")
    out.append("\tclasses = {")
    out.append("\t};")
    out.append("\tobjectVersion = 56;")
    out.append("\tobjects = {")
    out.append("")

    # PBXBuildFile
    out.append("/* Begin PBXBuildFile section */")
    for group, name, ref_u, build_u in src_entries:
        out.append("\t\t%s /* %s in Sources */ = {isa = PBXBuildFile; fileRef = %s /* %s */; };" % (build_u, name, ref_u, name))
    for name, ref_u, build_u, kind in resource_entries:
        out.append("\t\t%s /* %s in Resources */ = {isa = PBXBuildFile; fileRef = %s /* %s */; };" % (build_u, name, ref_u, name))
    out.append("/* End PBXBuildFile section */")
    out.append("")

    # PBXFileReference
    out.append("/* Begin PBXFileReference section */")
    for group, name, ref_u, build_u in src_entries:
        out.append("\t\t%s /* %s */ = {isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = %s; sourceTree = \"<group>\"; };" % (ref_u, name, "\"%s\"" % name if " " in name else name))
    for name, ref_u, build_u, kind in resource_entries:
        out.append("\t\t%s /* %s */ = {isa = PBXFileReference; lastKnownFileType = %s; path = %s; sourceTree = \"<group>\"; };" % (ref_u, name, kind, name))
    for name, ref_u, kind in plain_entries:
        out.append("\t\t%s /* %s */ = {isa = PBXFileReference; lastKnownFileType = %s; path = %s; sourceTree = \"<group>\"; };" % (ref_u, name, kind, name))
    out.append("\t\t%s /* %s.app */ = {isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = %s.app; sourceTree = BUILT_PRODUCTS_DIR; };" % (u_product_ref, PROJECT_NAME, PROJECT_NAME))
    out.append("/* End PBXFileReference section */")
    out.append("")

    # PBXFrameworksBuildPhase
    out.append("/* Begin PBXFrameworksBuildPhase section */")
    out.append("\t\t%s /* Frameworks */ = {" % u_frameworks_phase)
    out.append("\t\t\tisa = PBXFrameworksBuildPhase;")
    out.append("\t\t\tbuildActionMask = 2147483647;")
    out.append("\t\t\tfiles = (")
    out.append("\t\t\t);")
    out.append("\t\t\trunOnlyForDeploymentPostprocessing = 0;")
    out.append("\t\t};")
    out.append("/* End PBXFrameworksBuildPhase section */")
    out.append("")

    # PBXGroup
    out.append("/* Begin PBXGroup section */")
    out.append("\t\t%s = {" % u_main_group)
    out.append("\t\t\tisa = PBXGroup;")
    out.append("\t\t\tchildren = (")
    out.append("\t\t\t\t%s /* %s */," % (u_app_group, PROJECT_NAME))
    out.append("\t\t\t\t%s /* Products */," % u_products_group)
    out.append("\t\t\t);")
    out.append("\t\t\tsourceTree = \"<group>\";")
    out.append("\t\t};")
    out.append("\t\t%s /* Products */ = {" % u_products_group)
    out.append("\t\t\tisa = PBXGroup;")
    out.append("\t\t\tchildren = (")
    out.append("\t\t\t\t%s /* %s.app */," % (u_product_ref, PROJECT_NAME))
    out.append("\t\t\t);")
    out.append("\t\t\tname = Products;")
    out.append("\t\t\tsourceTree = \"<group>\";")
    out.append("\t\t};")
    out.append("\t\t%s /* %s */ = {" % (u_app_group, PROJECT_NAME))
    out.append("\t\t\tisa = PBXGroup;")
    out.append("\t\t\tchildren = (")
    for group, name, ref_u, build_u in src_entries:
        if group == "":
            out.append("\t\t\t\t%s /* %s */," % (ref_u, name))
    for group, files in GROUP_SOURCES:
        out.append("\t\t\t\t%s /* %s */," % (uid("group", group), group))
    for name, ref_u, build_u, kind in resource_entries:
        out.append("\t\t\t\t%s /* %s */," % (ref_u, name))
    for name, ref_u, kind in plain_entries:
        out.append("\t\t\t\t%s /* %s */," % (ref_u, name))
    out.append("\t\t\t);")
    out.append("\t\t\tpath = %s;" % PROJECT_NAME)
    out.append("\t\t\tsourceTree = \"<group>\";")
    out.append("\t\t};")
    for group, files in GROUP_SOURCES:
        out.append("\t\t%s /* %s */ = {" % (uid("group", group), group))
        out.append("\t\t\tisa = PBXGroup;")
        out.append("\t\t\tchildren = (")
        for name in files:
            out.append("\t\t\t\t%s /* %s */," % (uid("ref", group + "/" + name), name))
        out.append("\t\t\t);")
        out.append("\t\t\tpath = %s;" % group)
        out.append("\t\t\tsourceTree = \"<group>\";")
        out.append("\t\t};")
    out.append("/* End PBXGroup section */")
    out.append("")

    # PBXNativeTarget
    out.append("/* Begin PBXNativeTarget section */")
    out.append("\t\t%s /* %s */ = {" % (u_target, PROJECT_NAME))
    out.append("\t\t\tisa = PBXNativeTarget;")
    out.append("\t\t\tbuildConfigurationList = %s /* Build configuration list for PBXNativeTarget \"%s\" */;" % (u_target_cfg_list, PROJECT_NAME))
    out.append("\t\t\tbuildPhases = (")
    out.append("\t\t\t\t%s /* Sources */," % u_sources_phase)
    out.append("\t\t\t\t%s /* Frameworks */," % u_frameworks_phase)
    out.append("\t\t\t\t%s /* Resources */," % u_resources_phase)
    out.append("\t\t\t);")
    out.append("\t\t\tbuildRules = (")
    out.append("\t\t\t);")
    out.append("\t\t\tdependencies = (")
    out.append("\t\t\t);")
    out.append("\t\t\tname = %s;" % PROJECT_NAME)
    out.append("\t\t\tproductName = %s;" % PROJECT_NAME)
    out.append("\t\t\tproductReference = %s /* %s.app */;" % (u_product_ref, PROJECT_NAME))
    out.append("\t\t\tproductType = \"com.apple.product-type.application\";")
    out.append("\t\t};")
    out.append("/* End PBXNativeTarget section */")
    out.append("")

    # PBXProject
    out.append("/* Begin PBXProject section */")
    out.append("\t\t%s /* Project object */ = {" % u_project)
    out.append("\t\t\tisa = PBXProject;")
    out.append("\t\t\tattributes = {")
    out.append("\t\t\t\tBuildIndependentTargetsInParallel = 1;")
    out.append("\t\t\t\tLastSwiftUpdateCheck = 1500;")
    out.append("\t\t\t\tLastUpgradeCheck = 1500;")
    out.append("\t\t\t\tTargetAttributes = {")
    out.append("\t\t\t\t\t%s = {" % u_target)
    out.append("\t\t\t\t\t\tCreatedOnToolsVersion = 15.0;")
    out.append("\t\t\t\t\t};")
    out.append("\t\t\t\t};")
    out.append("\t\t\t};")
    out.append("\t\t\tbuildConfigurationList = %s /* Build configuration list for PBXProject \"%s\" */;" % (u_project_cfg_list, PROJECT_NAME))
    out.append("\t\t\tcompatibilityVersion = \"Xcode 14.0\";")
    out.append("\t\t\tdevelopmentRegion = \"zh-Hans\";")
    out.append("\t\t\thasScannedForEncodings = 0;")
    out.append("\t\t\tknownRegions = (")
    out.append("\t\t\t\t\"zh-Hans\",")
    out.append("\t\t\t\ten,")
    out.append("\t\t\t\tBase,")
    out.append("\t\t\t);")
    out.append("\t\t\tmainGroup = %s;" % u_main_group)
    out.append("\t\t\tproductRefGroup = %s /* Products */;" % u_products_group)
    out.append("\t\t\tprojectDirPath = \"\";")
    out.append("\t\t\tprojectRoot = \"\";")
    out.append("\t\t\ttargets = (")
    out.append("\t\t\t\t%s /* %s */," % (u_target, PROJECT_NAME))
    out.append("\t\t\t);")
    out.append("\t\t};")
    out.append("/* End PBXProject section */")
    out.append("")

    # PBXResourcesBuildPhase
    out.append("/* Begin PBXResourcesBuildPhase section */")
    out.append("\t\t%s /* Resources */ = {" % u_resources_phase)
    out.append("\t\t\tisa = PBXResourcesBuildPhase;")
    out.append("\t\t\tbuildActionMask = 2147483647;")
    out.append("\t\t\tfiles = (")
    for name, ref_u, build_u, kind in resource_entries:
        out.append("\t\t\t\t%s /* %s in Resources */," % (build_u, name))
    out.append("\t\t\t);")
    out.append("\t\t\trunOnlyForDeploymentPostprocessing = 0;")
    out.append("\t\t};")
    out.append("/* End PBXResourcesBuildPhase section */")
    out.append("")

    # PBXSourcesBuildPhase
    out.append("/* Begin PBXSourcesBuildPhase section */")
    out.append("\t\t%s /* Sources */ = {" % u_sources_phase)
    out.append("\t\t\tisa = PBXSourcesBuildPhase;")
    out.append("\t\t\tbuildActionMask = 2147483647;")
    out.append("\t\t\tfiles = (")
    for group, name, ref_u, build_u in src_entries:
        out.append("\t\t\t\t%s /* %s in Sources */," % (build_u, name))
    out.append("\t\t\t);")
    out.append("\t\t\trunOnlyForDeploymentPostprocessing = 0;")
    out.append("\t\t};")
    out.append("/* End PBXSourcesBuildPhase section */")
    out.append("")

    # XCBuildConfiguration
    project_common = [
        "ALWAYS_SEARCH_USER_PATHS = NO;",
        "CLANG_ANALYZER_NONNULL = YES;",
        "CLANG_ANALYZER_NUMBER_OBJECT_CONVERSION = YES_AGGRESSIVE;",
        "CLANG_ENABLE_MODULES = YES;",
        "CLANG_ENABLE_OBJC_ARC = YES;",
        "CLANG_ENABLE_OBJC_WEAK = YES;",
        "CLANG_WARN_BLOCK_CAPTURE_AUTORELEASING = YES;",
        "CLANG_WARN_BOOL_CONVERSION = YES;",
        "CLANG_WARN_COMMA = YES;",
        "CLANG_WARN_CONSTANT_CONVERSION = YES;",
        "CLANG_WARN_DOCUMENTATION_COMMENTS = YES;",
        "CLANG_WARN_EMPTY_BODY = YES;",
        "CLANG_WARN_ENUM_CONVERSION = YES;",
        "CLANG_WARN_INFINITE_RECURSION = YES;",
        "CLANG_WARN_INT_CONVERSION = YES;",
        "CLANG_WARN_NON_LITERAL_NULL_CONVERSION = YES;",
        "CLANG_WARN_OBJC_IMPLICIT_RETAIN_SELF = YES;",
        "CLANG_WARN_OBJC_LITERAL_CONVERSION = YES;",
        "CLANG_WARN_RANGE_LOOP_ANALYSIS = YES;",
        "CLANG_WARN_STRICT_PROTOTYPES = YES;",
        "CLANG_WARN_SUSPICIOUS_MOVE = YES;",
        "CLANG_WARN_UNGUARDED_AVAILABILITY = YES_AGGRESSIVE;",
        "CLANG_WARN_UNREACHABLE_CODE = YES;",
        "CLANG_WARN__DUPLICATE_METHOD_MATCH = YES;",
        "COPY_PHASE_STRIP = NO;",
        "ENABLE_STRICT_OBJC_MSGSEND = YES;",
        "ENABLE_USER_SCRIPT_SANDBOXING = NO;",
        "GCC_C_LANGUAGE_STANDARD = gnu17;",
        "GCC_NO_COMMON_BLOCKS = YES;",
        "GCC_WARN_64_TO_32_BIT_CONVERSION = YES;",
        "GCC_WARN_ABOUT_RETURN_TYPE = YES_ERROR;",
        "GCC_WARN_UNDECLARED_SELECTOR = YES;",
        "GCC_WARN_UNINITIALIZED_AUTOS = YES_AGGRESSIVE;",
        "GCC_WARN_UNUSED_FUNCTION = YES;",
        "GCC_WARN_UNUSED_VARIABLE = YES;",
        "IPHONEOS_DEPLOYMENT_TARGET = %s;" % DEPLOYMENT_TARGET,
        "LOCALIZATION_PREFERS_STRING_CATALOGS = YES;",
        "MTL_FAST_MATH = YES;",
        "SDKROOT = iphoneos;",
        "SWIFT_VERSION = 5.0;",
    ]

    project_debug_only = [
        "DEBUG_INFORMATION_FORMAT = dwarf;",
        "ENABLE_TESTABILITY = YES;",
        "GCC_DYNAMIC_NO_PIC = NO;",
        "GCC_OPTIMIZATION_LEVEL = 0;",
        "GCC_PREPROCESSOR_DEFINITIONS = (",
        "\t\t\t\t\t\"DEBUG=1\",",
        "\t\t\t\t\t\"$(inherited)\",",
        "\t\t\t\t);",
        "MTL_ENABLE_DEBUG_INFO = INCLUDE_SOURCE;",
        "ONLY_ACTIVE_ARCH = YES;",
        "SWIFT_ACTIVE_COMPILATION_CONDITIONS = \"DEBUG $(inherited)\";",
        "SWIFT_OPTIMIZATION_LEVEL = \"-Onone\";",
    ]

    project_release_only = [
        "DEBUG_INFORMATION_FORMAT = \"dwarf-with-dsym\";",
        "ENABLE_NS_ASSERTIONS = NO;",
        "MTL_ENABLE_DEBUG_INFO = NO;",
        "SWIFT_COMPILATION_MODE = wholemodule;",
        "VALIDATE_PRODUCT = YES;",
    ]

    target_common = [
        "ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon;",
        "ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME = AccentColor;",
        "CODE_SIGN_STYLE = Automatic;",
        "CURRENT_PROJECT_VERSION = 1;",
        "ENABLE_PREVIEWS = YES;",
        "GENERATE_INFOPLIST_FILE = NO;",
        "INFOPLIST_FILE = \"%s/Info.plist\";" % PROJECT_NAME,
        "LD_RUNPATH_SEARCH_PATHS = (",
        "\t\t\t\t\t\"$(inherited)\",",
        "\t\t\t\t\t\"@executable_path/Frameworks\",",
        "\t\t\t\t);",
        "MARKETING_VERSION = 1.0;",
        "PRODUCT_BUNDLE_IDENTIFIER = %s;" % BUNDLE_ID,
        "PRODUCT_NAME = \"$(TARGET_NAME)\";",
        "SWIFT_EMIT_LOC_STRINGS = YES;",
        "TARGETED_DEVICE_FAMILY = 1;",
    ]

    def emit_config(uuid_value, name, settings):
        out.append("\t\t%s /* %s */ = {" % (uuid_value, name))
        out.append("\t\t\tisa = XCBuildConfiguration;")
        out.append("\t\t\tbuildSettings = {")
        for line in settings:
            out.append("\t\t\t\t" + line)
        out.append("\t\t\t};")
        out.append("\t\t\tname = %s;" % name)
        out.append("\t\t};")

    out.append("/* Begin XCBuildConfiguration section */")
    emit_config(u_project_debug, "Debug", project_common + project_debug_only)
    emit_config(u_project_release, "Release", project_common + project_release_only)
    emit_config(u_target_debug, "Debug", target_common)
    emit_config(u_target_release, "Release", target_common)
    out.append("/* End XCBuildConfiguration section */")
    out.append("")

    # XCConfigurationList
    out.append("/* Begin XCConfigurationList section */")
    out.append("\t\t%s /* Build configuration list for PBXProject \"%s\" */ = {" % (u_project_cfg_list, PROJECT_NAME))
    out.append("\t\t\tisa = XCConfigurationList;")
    out.append("\t\t\tbuildConfigurations = (")
    out.append("\t\t\t\t%s /* Debug */," % u_project_debug)
    out.append("\t\t\t\t%s /* Release */," % u_project_release)
    out.append("\t\t\t);")
    out.append("\t\t\tdefaultConfigurationIsVisible = 0;")
    out.append("\t\t\tdefaultConfigurationName = Release;")
    out.append("\t\t};")
    out.append("\t\t%s /* Build configuration list for PBXNativeTarget \"%s\" */ = {" % (u_target_cfg_list, PROJECT_NAME))
    out.append("\t\t\tisa = XCConfigurationList;")
    out.append("\t\t\tbuildConfigurations = (")
    out.append("\t\t\t\t%s /* Debug */," % u_target_debug)
    out.append("\t\t\t\t%s /* Release */," % u_target_release)
    out.append("\t\t\t);")
    out.append("\t\t\tdefaultConfigurationIsVisible = 0;")
    out.append("\t\t\tdefaultConfigurationName = Release;")
    out.append("\t\t};")
    out.append("/* End XCConfigurationList section */")
    out.append("")

    out.append("\t};")
    out.append("\trootObject = %s /* Project object */;" % u_project)
    out.append("}")
    out.append("")

    return "\n".join(out), u_target


def build_scheme(target_uuid):
    return """<?xml version="1.0" encoding="UTF-8"?>
<Scheme
   LastUpgradeVersion = "1500"
   version = "1.7">
   <BuildAction
      parallelizeBuildables = "YES"
      buildImplicitDependencies = "YES">
      <BuildActionEntries>
         <BuildActionEntry
            buildForTesting = "YES"
            buildForRunning = "YES"
            buildForProfiling = "YES"
            buildForArchiving = "YES"
            buildForAnalyzing = "YES">
            <BuildableReference
               BuildableIdentifier = "primary"
               BlueprintIdentifier = "%s"
               BuildableName = "%s.app"
               BlueprintName = "%s"
               ReferencedContainer = "container:%s.xcodeproj">
            </BuildableReference>
         </BuildActionEntry>
      </BuildActionEntries>
   </BuildAction>
   <TestAction
      buildConfiguration = "Debug"
      selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB"
      selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB"
      shouldUseLaunchSchemeArgsEnv = "YES">
      <Testables>
      </Testables>
   </TestAction>
   <LaunchAction
      buildConfiguration = "Debug"
      selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB"
      selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB"
      launchStyle = "0"
      useCustomWorkingDirectory = "NO"
      ignoresPersistentStateOnLaunch = "NO"
      debugDocumentVersioning = "YES"
      debugServiceExtension = "internal"
      allowLocationSimulation = "YES">
      <BuildableProductRunnable
         runnableDebuggingMode = "0">
         <BuildableReference
            BuildableIdentifier = "primary"
            BlueprintIdentifier = "%s"
            BuildableName = "%s.app"
            BlueprintName = "%s"
            ReferencedContainer = "container:%s.xcodeproj">
         </BuildableReference>
      </BuildableProductRunnable>
   </LaunchAction>
   <ProfileAction
      buildConfiguration = "Release"
      shouldUseLaunchSchemeArgsEnv = "YES"
      savedToolIdentifier = ""
      useCustomWorkingDirectory = "NO"
      debugDocumentVersioning = "YES">
      <BuildableProductRunnable
         runnableDebuggingMode = "0">
         <BuildableReference
            BuildableIdentifier = "primary"
            BlueprintIdentifier = "%s"
            BuildableName = "%s.app"
            BlueprintName = "%s"
            ReferencedContainer = "container:%s.xcodeproj">
         </BuildableReference>
      </BuildableProductRunnable>
   </ProfileAction>
   <AnalyzeAction
      buildConfiguration = "Debug">
   </AnalyzeAction>
   <ArchiveAction
      buildConfiguration = "Release"
      revealArchiveInOrganizer = "YES">
   </ArchiveAction>
</Scheme>
""" % (target_uuid, PROJECT_NAME, PROJECT_NAME, PROJECT_NAME,
       target_uuid, PROJECT_NAME, PROJECT_NAME, PROJECT_NAME,
       target_uuid, PROJECT_NAME, PROJECT_NAME, PROJECT_NAME)


PROJECT_YML = """# XcodeGen 兜底方案：如果手写工程打不开，或者想重新生成一遍工程，用它。
#   1) brew install xcodegen
#   2) 在本目录执行：xcodegen generate
#   3) 打开 GateRemote.xcodeproj
name: GateRemote

options:
  bundleIdPrefix: com.dazha
  createIntermediateGroups: true
  deploymentTarget:
    iOS: "16.0"
  xcodeVersion: "15.0"

settings:
  base:
    SWIFT_VERSION: "5.0"
    IPHONEOS_DEPLOYMENT_TARGET: "16.0"

targets:
  GateRemote:
    type: application
    platform: iOS
    sources:
      - path: GateRemote
    settings:
      base:
        PRODUCT_BUNDLE_IDENTIFIER: %(bundle)s
        PRODUCT_NAME: "$(TARGET_NAME)"
        MARKETING_VERSION: "1.0"
        CURRENT_PROJECT_VERSION: "1"
        TARGETED_DEVICE_FAMILY: "1"
        GENERATE_INFOPLIST_FILE: NO
        INFOPLIST_FILE: GateRemote/Info.plist
        ASSETCATALOG_COMPILER_APPICON_NAME: AppIcon
        ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME: AccentColor
        CODE_SIGN_STYLE: Automatic
        ENABLE_PREVIEWS: YES
        SWIFT_EMIT_LOC_STRINGS: YES
""" % {"bundle": BUNDLE_ID}


def main():
    check_sources()

    pbxproj, target_uuid = build_pbxproj()

    xcodeproj = os.path.join(ROOT, PROJECT_NAME + ".xcodeproj")
    scheme_dir = os.path.join(xcodeproj, "xcshareddata", "xcschemes")
    os.makedirs(scheme_dir, exist_ok=True)

    pbxproj_path = os.path.join(xcodeproj, "project.pbxproj")
    with open(pbxproj_path, "w", encoding="utf-8") as handle:
        handle.write(pbxproj)

    scheme_path = os.path.join(scheme_dir, PROJECT_NAME + ".xcscheme")
    with open(scheme_path, "w", encoding="utf-8") as handle:
        handle.write(build_scheme(target_uuid))

    yml_path = os.path.join(ROOT, "project.yml")
    with open(yml_path, "w", encoding="utf-8") as handle:
        handle.write(PROJECT_YML)

    print("已生成：")
    print("  " + pbxproj_path)
    print("  " + scheme_path)
    print("  " + yml_path)
    print("target UUID = " + target_uuid)


if __name__ == "__main__":
    main()

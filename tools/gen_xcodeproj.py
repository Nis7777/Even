#!/usr/bin/env python3
"""Generate Brow.xcodeproj without XcodeGen.

Uses Xcode 16+ file-system synchronized folders (objectVersion 77), so every
file placed under Brow/, BrowTests/ or BrowUITests/ is part of its target
without editing this script. Run: python3 tools/gen_xcodeproj.py [project-root]
"""
import hashlib, os, sys

ROOT = sys.argv[1] if len(sys.argv) > 1 else os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
NAME = "Brow"
BUNDLE_ID = "dev.local.brow"          # development identifier until the owner supplies one
DEPLOY = "17.0"

def oid(*parts):
    return hashlib.md5("/".join(parts).encode()).hexdigest()[:24].upper()

objs = {}
def add(key, isa, **fields):
    i = oid(key)
    objs[i] = (isa, fields)
    return i

def q(v):
    if isinstance(v, list):
        return "(" + "".join(q(x) + ", " for x in v) + ")"
    if isinstance(v, dict):
        return "{" + "".join(f"{k} = {q(x)}; " for k, x in v.items()) + "}"
    s = str(v)
    if s and all(c.isalnum() or c in "._/$" for c in s) and not s[0].isdigit():
        return s
    if s and all(c.isdigit() for c in s) and len(s) < 6 and s[0] != "0":
        return s
    return '"' + s.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n") + '"'

common_target = {
    "CODE_SIGN_STYLE": "Automatic",
    "DEVELOPMENT_TEAM": "",
    "IPHONEOS_DEPLOYMENT_TARGET": DEPLOY,
    "SDKROOT": "iphoneos",
    "SWIFT_VERSION": "5.0",
    "TARGETED_DEVICE_FAMILY": "1",
    "SUPPORTED_PLATFORMS": "iphoneos iphonesimulator",
    "SUPPORTS_MACCATALYST": "NO",
    "SUPPORTS_MAC_DESIGNED_FOR_IPHONE_IPAD": "NO",
    "SUPPORTS_XR_DESIGNED_FOR_IPHONE_IPAD": "NO",
}

app_settings = dict(common_target, **{
    "PRODUCT_NAME": "$(TARGET_NAME)",
    "PRODUCT_BUNDLE_IDENTIFIER": BUNDLE_ID,
    "MARKETING_VERSION": "0.1.0",
    "CURRENT_PROJECT_VERSION": "1",
    "GENERATE_INFOPLIST_FILE": "YES",
    "INFOPLIST_FILE": "Config/Info.plist",
    "INFOPLIST_KEY_CFBundleDisplayName": "Even",
    "INFOPLIST_KEY_LSApplicationCategoryType": "public.app-category.lifestyle",
    "INFOPLIST_KEY_NSCameraUsageDescription": "Even uses the front camera to measure and outline your eyebrows on this iPhone. Images are processed on the device.",
    "INFOPLIST_KEY_NSMicrophoneUsageDescription": "Say \u201cnext\u201d to move through the mirror guide without touching your phone.",
    "INFOPLIST_KEY_NSSpeechRecognitionUsageDescription": "Even listens for \u201cnext\u201d on this iPhone so you can keep your hands free.",
    "INFOPLIST_KEY_NSPhotoLibraryAddUsageDescription": "Save the brow image or video you chose to export to your photo library.",
    "INFOPLIST_KEY_UISupportedInterfaceOrientations_iPhone": "UIInterfaceOrientationPortrait",
    "INFOPLIST_KEY_UIApplicationSceneManifest_Generation": "YES",
    "INFOPLIST_KEY_UIApplicationSupportsIndirectInputEvents": "YES",
    "INFOPLIST_KEY_ITSAppUsesNonExemptEncryption": "NO",
    "ASSETCATALOG_COMPILER_APPICON_NAME": "AppIcon",
    "ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME": "AccentColor",
    "ENABLE_PREVIEWS": "YES",
    "LD_RUNPATH_SEARCH_PATHS": "$(inherited) @executable_path/Frameworks",
    "SWIFT_EMIT_LOC_STRINGS": "YES",
    "LOCALIZATION_PREFERS_STRING_CATALOGS": "YES",
})

unit_settings = dict(common_target, **{
    "PRODUCT_NAME": "$(TARGET_NAME)",
    "PRODUCT_BUNDLE_IDENTIFIER": BUNDLE_ID + ".tests",
    "GENERATE_INFOPLIST_FILE": "YES",
    "BUNDLE_LOADER": "$(TEST_HOST)",
    "TEST_HOST": "$(BUILT_PRODUCTS_DIR)/Brow.app/$(BUNDLE_EXECUTABLE_FOLDER_PATH)/Brow",
    "MARKETING_VERSION": "0.1.0",
    "CURRENT_PROJECT_VERSION": "1",
})

ui_settings = dict(common_target, **{
    "PRODUCT_NAME": "$(TARGET_NAME)",
    "PRODUCT_BUNDLE_IDENTIFIER": BUNDLE_ID + ".uitests",
    "GENERATE_INFOPLIST_FILE": "YES",
    "TEST_TARGET_NAME": "Brow",
    "MARKETING_VERSION": "0.1.0",
    "CURRENT_PROJECT_VERSION": "1",
})

project_common = {
    "ALWAYS_SEARCH_USER_PATHS": "NO",
    "CLANG_ENABLE_MODULES": "YES",
    "CLANG_ENABLE_OBJC_ARC": "YES",
    "ENABLE_STRICT_OBJC_MSGSEND": "YES",
    "ENABLE_USER_SCRIPT_SANDBOXING": "YES",
    "GCC_C_LANGUAGE_STANDARD": "gnu17",
    "IPHONEOS_DEPLOYMENT_TARGET": DEPLOY,
    "SDKROOT": "iphoneos",
    "SWIFT_VERSION": "5.0",
    "ASSETCATALOG_COMPILER_GENERATE_SWIFT_ASSET_SYMBOL_EXTENSIONS": "YES",
    "STRING_CATALOG_GENERATE_SYMBOLS": "YES",
}
project_debug = dict(project_common, **{
    "DEBUG_INFORMATION_FORMAT": "dwarf",
    "ENABLE_TESTABILITY": "YES",
    "GCC_OPTIMIZATION_LEVEL": "0",
    "GCC_PREPROCESSOR_DEFINITIONS": ["DEBUG=1", "$(inherited)"],
    "ONLY_ACTIVE_ARCH": "YES",
    "SWIFT_ACTIVE_COMPILATION_CONDITIONS": "DEBUG $(inherited)",
    "SWIFT_OPTIMIZATION_LEVEL": "-Onone",
    "MTL_ENABLE_DEBUG_INFO": "INCLUDE_SOURCE",
})
project_release = dict(project_common, **{
    "DEBUG_INFORMATION_FORMAT": "dwarf-with-dsym",
    "ENABLE_NS_ASSERTIONS": "NO",
    "SWIFT_COMPILATION_MODE": "wholemodule",
    "VALIDATE_PRODUCT": "YES",
    "MTL_ENABLE_DEBUG_INFO": "NO",
})

def config_list(key, debug, release):
    d = add(key + "/Debug", "XCBuildConfiguration", buildSettings=debug, name="Debug")
    r = add(key + "/Release", "XCBuildConfiguration", buildSettings=release, name="Release")
    return add(key + "/list", "XCConfigurationList", buildConfigurations=[d, r],
               defaultConfigurationIsVisible="0", defaultConfigurationName="Release")

# Synchronized source folders
app_group = add("group/Brow", "PBXFileSystemSynchronizedRootGroup", path="Brow", sourceTree="<group>")
unit_group = add("group/BrowTests", "PBXFileSystemSynchronizedRootGroup", path="BrowTests", sourceTree="<group>")
ui_group = add("group/BrowUITests", "PBXFileSystemSynchronizedRootGroup", path="BrowUITests", sourceTree="<group>")

# Plain references for files that must stay out of the synchronized folders
info_ref = add("ref/Info.plist", "PBXFileReference", lastKnownFileType="text.plist.xml", path="Info.plist", sourceTree="<group>")
config_group = add("group/Config", "PBXGroup", children=[info_ref], path="Config", sourceTree="<group>")
storekit_ref = add("ref/storekit", "PBXFileReference", lastKnownFileType="text", path="Brow.storekit", sourceTree="<group>")
readme_ref = add("ref/readme", "PBXFileReference", lastKnownFileType="net.daringfireball.markdown", path="README.md", sourceTree="<group>")
pkg_folder = add("ref/pkgfolder", "PBXFileReference", lastKnownFileType="wrapper", path="Packages/BrowTracking", sourceTree="<group>", name="BrowTracking")

app_product = add("product/app", "PBXFileReference", explicitFileType="wrapper.application", includeInIndex="0", path="Brow.app", sourceTree="BUILT_PRODUCTS_DIR")
unit_product = add("product/unit", "PBXFileReference", explicitFileType="wrapper.cfbundle", includeInIndex="0", path="BrowTests.xctest", sourceTree="BUILT_PRODUCTS_DIR")
ui_product = add("product/ui", "PBXFileReference", explicitFileType="wrapper.cfbundle", includeInIndex="0", path="BrowUITests.xctest", sourceTree="BUILT_PRODUCTS_DIR")
products = add("group/Products", "PBXGroup", children=[app_product, unit_product, ui_product], name="Products", sourceTree="<group>")
main_group = add("group/main", "PBXGroup",
                 children=[readme_ref, storekit_ref, config_group, pkg_folder, app_group, unit_group, ui_group, products],
                 sourceTree="<group>")

pkg_ref = add("pkg/BrowTracking", "XCLocalSwiftPackageReference", relativePath="Packages/BrowTracking")
pkg_dep = add("pkgdep/BrowTracking", "XCSwiftPackageProductDependency", package=pkg_ref, productName="BrowTracking")
pkg_build = add("build/BrowTracking", "PBXBuildFile", productRef=pkg_dep)

def phases(prefix, frameworks=()):
    s = add(prefix + "/sources", "PBXSourcesBuildPhase", buildActionMask="2147483647", files=[], runOnlyForDeploymentPostprocessing="0")
    f = add(prefix + "/frameworks", "PBXFrameworksBuildPhase", buildActionMask="2147483647", files=list(frameworks), runOnlyForDeploymentPostprocessing="0")
    r = add(prefix + "/resources", "PBXResourcesBuildPhase", buildActionMask="2147483647", files=[], runOnlyForDeploymentPostprocessing="0")
    return [s, f, r]

app_target = add("target/Brow", "PBXNativeTarget",
    buildConfigurationList=config_list("cfg/Brow", app_settings, app_settings),
    buildPhases=phases("Brow", [pkg_build]), buildRules=[], dependencies=[],
    fileSystemSynchronizedGroups=[app_group], name="Brow",
    packageProductDependencies=[pkg_dep], productName="Brow",
    productReference=app_product, productType="com.apple.product-type.application")

project_id = oid("project")

def dependency(key):
    proxy = add(key + "/proxy", "PBXContainerItemProxy", containerPortal=project_id, proxyType="1",
                remoteGlobalIDString=app_target, remoteInfo="Brow")
    return add(key + "/dep", "PBXTargetDependency", target=app_target, targetProxy=proxy)

unit_target = add("target/BrowTests", "PBXNativeTarget",
    buildConfigurationList=config_list("cfg/BrowTests", unit_settings, unit_settings),
    buildPhases=phases("BrowTests"), buildRules=[], dependencies=[dependency("unitdep")],
    fileSystemSynchronizedGroups=[unit_group], name="BrowTests", productName="BrowTests",
    productReference=unit_product, productType="com.apple.product-type.bundle.unit-test")
ui_target = add("target/BrowUITests", "PBXNativeTarget",
    buildConfigurationList=config_list("cfg/BrowUITests", ui_settings, ui_settings),
    buildPhases=phases("BrowUITests"), buildRules=[], dependencies=[dependency("uidep")],
    fileSystemSynchronizedGroups=[ui_group], name="BrowUITests", productName="BrowUITests",
    productReference=ui_product, productType="com.apple.product-type.bundle.ui-testing")

objs[project_id] = ("PBXProject", dict(
    attributes={"BuildIndependentTargetsInParallel": "1", "LastSwiftUpdateCheck": "1600", "LastUpgradeCheck": "1600",
                "TargetAttributes": {app_target: {"CreatedOnToolsVersion": "16.0"},
                                     unit_target: {"CreatedOnToolsVersion": "16.0", "TestTargetID": app_target},
                                     ui_target: {"CreatedOnToolsVersion": "16.0", "TestTargetID": app_target}}},
    buildConfigurationList=config_list("cfg/project", project_debug, project_release),
    compatibilityVersion="Xcode 15.0", developmentRegion="en", hasScannedForEncodings="0",
    knownRegions=["en", "Base", "pt-PT"], mainGroup=main_group, minimizedProjectReferenceProxies="1",
    packageReferences=[pkg_ref], preferredProjectObjectVersion="77", productRefGroup=products,
    projectDirPath="", projectRoot="", targets=[app_target, unit_target, ui_target]))

out = ["// !$*UTF8*$!", "{", "\tarchiveVersion = 1;", "\tclasses = {", "\t};", "\tobjectVersion = 77;", "\tobjects = {"]
by_isa = {}
for i, (isa, f) in objs.items():
    by_isa.setdefault(isa, []).append((i, f))
for isa in sorted(by_isa):
    out.append(f"\n/* Begin {isa} section */")
    for i, f in sorted(by_isa[isa]):
        body = "".join(f"\n\t\t\t{k} = {q(v)};" for k, v in f.items())
        out.append(f"\t\t{i} = {{\n\t\t\tisa = {isa};{body}\n\t\t}};")
    out.append(f"/* End {isa} section */")
out += ["\t};", f"\trootObject = {project_id};", "}", ""]

proj = os.path.join(ROOT, NAME + ".xcodeproj")
os.makedirs(os.path.join(proj, "project.xcworkspace", "xcshareddata"), exist_ok=True)
os.makedirs(os.path.join(proj, "xcshareddata", "xcschemes"), exist_ok=True)
open(os.path.join(proj, "project.pbxproj"), "w").write("\n".join(out))
open(os.path.join(proj, "project.xcworkspace", "contents.xcworkspacedata"), "w").write(
    '<?xml version="1.0" encoding="UTF-8"?>\n<Workspace version = "1.0">\n   <FileRef location = "self:">\n   </FileRef>\n</Workspace>\n')
# Keep DerivedData beside the project so build logs can be inspected from the folder.
open(os.path.join(proj, "project.xcworkspace", "xcshareddata", "WorkspaceSettings.xcsettings"), "w").write(
    '<?xml version="1.0" encoding="UTF-8"?>\n<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">\n'
    '<plist version="1.0">\n<dict>\n\t<key>DerivedDataCustomLocation</key>\n\t<string>DerivedData</string>\n'
    '\t<key>DerivedDataLocationStyle</key>\n\t<string>WorkspaceRelativePath</string>\n</dict>\n</plist>\n')

def ref(t, name, product):
    return (f'<BuildableReference BuildableIdentifier = "primary" BlueprintIdentifier = "{t}" '
            f'BuildableName = "{product}" BlueprintName = "{name}" ReferencedContainer = "container:Brow.xcodeproj"></BuildableReference>')

scheme = f'''<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion = "1600" version = "1.7">
   <BuildAction parallelizeBuildables = "YES" buildImplicitDependencies = "YES">
      <BuildActionEntries>
         <BuildActionEntry buildForTesting = "YES" buildForRunning = "YES" buildForProfiling = "YES" buildForArchiving = "YES" buildForAnalyzing = "YES">
            {ref(app_target, "Brow", "Brow.app")}
         </BuildActionEntry>
      </BuildActionEntries>
   </BuildAction>
   <TestAction buildConfiguration = "Debug" selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB" shouldUseLaunchSchemeArgsEnv = "YES">
      <Testables>
         <TestableReference skipped = "NO" parallelizable = "YES">
            {ref(unit_target, "BrowTests", "BrowTests.xctest")}
         </TestableReference>
         <TestableReference skipped = "NO" parallelizable = "NO">
            {ref(ui_target, "BrowUITests", "BrowUITests.xctest")}
         </TestableReference>
      </Testables>
   </TestAction>
   <LaunchAction buildConfiguration = "Debug" selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB" launchStyle = "0" useCustomWorkingDirectory = "NO" ignoresPersistentStateOnLaunch = "NO" debugDocumentVersioning = "YES" debugServiceExtension = "internal" allowLocationSimulation = "YES">
      <BuildableProductRunnable runnableDebuggingMode = "0">
         {ref(app_target, "Brow", "Brow.app")}
      </BuildableProductRunnable>
      <StoreKitConfigurationFileReference identifier = "../../Brow.storekit">
      </StoreKitConfigurationFileReference>
   </LaunchAction>
   <ProfileAction buildConfiguration = "Release" shouldUseLaunchSchemeArgsEnv = "YES" savedToolIdentifier = "" useCustomWorkingDirectory = "NO" debugDocumentVersioning = "YES">
      <BuildableProductRunnable runnableDebuggingMode = "0">
         {ref(app_target, "Brow", "Brow.app")}
      </BuildableProductRunnable>
   </ProfileAction>
   <AnalyzeAction buildConfiguration = "Debug"></AnalyzeAction>
   <ArchiveAction buildConfiguration = "Release" revealArchiveInOrganizer = "YES"></ArchiveAction>
</Scheme>
'''
open(os.path.join(proj, "xcshareddata", "xcschemes", "Brow.xcscheme"), "w").write(scheme)
print("Wrote", proj, len(objs), "objects")

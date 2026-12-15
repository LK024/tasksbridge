"""Writes TasksBridge.xcodeproj/project.pbxproj.

Targets: the menu bar app (TasksBridge) and its WidgetKit extension (TasksBridgeWidgets).
Sources live in folder-synchronised groups, so adding .swift files needs no change here.
Run from the project root:  python3 tools/gen_project.py
"""

TEAM = "X5GCB9AMNH"
NAMES = ["app", "info", "group", "frameworks", "main", "products", "target", "sources", "resources", "project",
         "projCfgList", "targetCfgList", "projDebug", "projRelease", "tgtDebug", "tgtRelease",
         "appex", "widgetsGroup", "sharedGroup", "widget", "wSources", "wFrameworks", "wResources", "wCfgList",
         "wDebug", "wRelease", "embed", "embedFile", "proxy", "dependency", "wInfo", "appEnt", "wEnt"]
I = {name: "7B1D" + format(n, "020X") for n, name in enumerate(NAMES, start=1)}

COMMON = """				ALWAYS_SEARCH_USER_PATHS = NO;
				CLANG_ENABLE_MODULES = YES;
				ENABLE_USER_SCRIPT_SANDBOXING = YES;
				MACOSX_DEPLOYMENT_TARGET = 15.0;
				SDKROOT = macosx;
				SWIFT_VERSION = 5.0;"""
PROJ_DEBUG = COMMON + """
				COPY_PHASE_STRIP = NO;
				DEBUG_INFORMATION_FORMAT = dwarf;
				ENABLE_TESTABILITY = YES;
				GCC_OPTIMIZATION_LEVEL = 0;
				ONLY_ACTIVE_ARCH = YES;
				SWIFT_ACTIVE_COMPILATION_CONDITIONS = "DEBUG $(inherited)";
				SWIFT_OPTIMIZATION_LEVEL = "-Onone";"""
PROJ_RELEASE = COMMON + """
				COPY_PHASE_STRIP = NO;
				DEBUG_INFORMATION_FORMAT = "dwarf-with-dsym";
				SWIFT_COMPILATION_MODE = wholemodule;"""
SIGNING = f"""				CODE_SIGN_IDENTITY = "Apple Development";
				CODE_SIGN_STYLE = Manual;
				DEVELOPMENT_TEAM = {TEAM};
				PROVISIONING_PROFILE_SPECIFIER = "";
				ENABLE_HARDENED_RUNTIME = NO;
				CURRENT_PROJECT_VERSION = 1;
				MARKETING_VERSION = 0.2;
				GENERATE_INFOPLIST_FILE = YES;
				INFOPLIST_KEY_CFBundleDisplayName = TasksBridge;
				PRODUCT_NAME = "$(TARGET_NAME)";"""
APP = SIGNING + """
				ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon;
				CODE_SIGN_ENTITLEMENTS = TasksBridge.entitlements;
				COMBINE_HIDPI_IMAGES = YES;
				ENABLE_APP_SANDBOX = NO;
				INFOPLIST_FILE = Info.plist;
				INFOPLIST_KEY_LSApplicationCategoryType = "public.app-category.productivity";
				LD_RUNPATH_SEARCH_PATHS = (
					"$(inherited)",
					"@executable_path/../Frameworks",
				);
				PRODUCT_BUNDLE_IDENTIFIER = com.luigiquitadamo.TasksBridge;"""
WIDGET = SIGNING + """
				CODE_SIGN_ENTITLEMENTS = TasksBridgeWidgets.entitlements;
				INFOPLIST_FILE = "TasksBridgeWidgets-Info.plist";
				LD_RUNPATH_SEARCH_PATHS = (
					"$(inherited)",
					"@executable_path/../Frameworks",
					"@executable_path/../../../../Frameworks",
				);
				PRODUCT_BUNDLE_IDENTIFIER = com.luigiquitadamo.TasksBridge.Widgets;
				SKIP_INSTALL = YES;"""


def cfg(key, name, body):
    return f"""		{I[key]} /* {name} */ = {{
			isa = XCBuildConfiguration;
			buildSettings = {{
{body}
			}};
			name = {name};
		}};
"""


def phase(key, isa, name):
    return f"""		{I[key]} /* {name} */ = {{
			isa = {isa};
			buildActionMask = 2147483647;
			files = (
			);
			runOnlyForDeploymentPostprocessing = 0;
		}};
"""


def synced(key, path):
    return f"""		{I[key]} /* {path} */ = {{
			isa = PBXFileSystemSynchronizedRootGroup;
			path = {path};
			sourceTree = "<group>";
		}};
"""


def cfglist(key, comment, debug, release):
    return f"""		{I[key]} /* Build configuration list for {comment} */ = {{
			isa = XCConfigurationList;
			buildConfigurations = (
				{I[debug]} /* Debug */,
				{I[release]} /* Release */,
			);
			defaultConfigurationIsVisible = 0;
			defaultConfigurationName = Release;
		}};
"""


def target(key, name, cfg_list, phases, groups, product, product_type, deps=()):
    lines = "\n".join(f"				{I[p]}," for p in phases)
    grps = "\n".join(f"				{I[g]}," for g in groups)
    dep = "\n".join(f"				{I[d]}," for d in deps)
    return f"""		{I[key]} /* {name} */ = {{
			isa = PBXNativeTarget;
			buildConfigurationList = {I[cfg_list]};
			buildPhases = (
{lines}
			);
			buildRules = (
			);
			dependencies = (
{dep}
			);
			fileSystemSynchronizedGroups = (
{grps}
			);
			name = {name};
			packageProductDependencies = (
			);
			productName = {name};
			productReference = {I[product]};
			productType = "{product_type}";
		}};
"""


def file_ref(key, path, kind):
    return f'		{I[key]} /* {path} */ = {{isa = PBXFileReference; lastKnownFileType = {kind}; path = "{path}"; sourceTree = "<group>"; }};\n'


pbx = f"""// !$*UTF8*$!
{{
	archiveVersion = 1;
	classes = {{
	}};
	objectVersion = 77;
	objects = {{

/* Begin PBXBuildFile section */
		{I['embedFile']} /* TasksBridgeWidgets.appex in Embed Foundation Extensions */ = {{isa = PBXBuildFile; fileRef = {I['appex']}; settings = {{ATTRIBUTES = (RemoveHeadersOnCopy, ); }}; }};
/* End PBXBuildFile section */

/* Begin PBXContainerItemProxy section */
		{I['proxy']} /* PBXContainerItemProxy */ = {{
			isa = PBXContainerItemProxy;
			containerPortal = {I['project']};
			proxyType = 1;
			remoteGlobalIDString = {I['widget']};
			remoteInfo = TasksBridgeWidgets;
		}};
/* End PBXContainerItemProxy section */

/* Begin PBXCopyFilesBuildPhase section */
		{I['embed']} /* Embed Foundation Extensions */ = {{
			isa = PBXCopyFilesBuildPhase;
			buildActionMask = 2147483647;
			dstPath = "";
			dstSubfolderSpec = 13;
			files = (
				{I['embedFile']},
			);
			name = "Embed Foundation Extensions";
			runOnlyForDeploymentPostprocessing = 0;
		}};
/* End PBXCopyFilesBuildPhase section */

/* Begin PBXFileReference section */
		{I['app']} /* TasksBridge.app */ = {{isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = TasksBridge.app; sourceTree = BUILT_PRODUCTS_DIR; }};
		{I['appex']} /* TasksBridgeWidgets.appex */ = {{isa = PBXFileReference; explicitFileType = "wrapper.app-extension"; includeInIndex = 0; path = TasksBridgeWidgets.appex; sourceTree = BUILT_PRODUCTS_DIR; }};
{file_ref('info', 'Info.plist', 'text.plist.xml')}{file_ref('wInfo', 'TasksBridgeWidgets-Info.plist', 'text.plist.xml')}{file_ref('appEnt', 'TasksBridge.entitlements', 'text.plist.entitlements')}{file_ref('wEnt', 'TasksBridgeWidgets.entitlements', 'text.plist.entitlements')}/* End PBXFileReference section */

/* Begin PBXFileSystemSynchronizedRootGroup section */
{synced('group', 'TasksBridge')}{synced('sharedGroup', 'Shared')}{synced('widgetsGroup', 'TasksBridgeWidgets')}/* End PBXFileSystemSynchronizedRootGroup section */

/* Begin PBXFrameworksBuildPhase section */
{phase('frameworks', 'PBXFrameworksBuildPhase', 'Frameworks')}{phase('wFrameworks', 'PBXFrameworksBuildPhase', 'Frameworks')}/* End PBXFrameworksBuildPhase section */

/* Begin PBXGroup section */
		{I['main']} = {{
			isa = PBXGroup;
			children = (
				{I['info']},
				{I['appEnt']},
				{I['wInfo']},
				{I['wEnt']},
				{I['group']},
				{I['sharedGroup']},
				{I['widgetsGroup']},
				{I['products']},
			);
			sourceTree = "<group>";
		}};
		{I['products']} /* Products */ = {{
			isa = PBXGroup;
			children = (
				{I['app']},
				{I['appex']},
			);
			name = Products;
			sourceTree = "<group>";
		}};
/* End PBXGroup section */

/* Begin PBXNativeTarget section */
{target('target', 'TasksBridge', 'targetCfgList', ['sources', 'frameworks', 'resources', 'embed'], ['group', 'sharedGroup'], 'app', 'com.apple.product-type.application', deps=['dependency'])}{target('widget', 'TasksBridgeWidgets', 'wCfgList', ['wSources', 'wFrameworks', 'wResources'], ['widgetsGroup', 'sharedGroup'], 'appex', 'com.apple.product-type.app-extension')}/* End PBXNativeTarget section */

/* Begin PBXProject section */
		{I['project']} /* Project object */ = {{
			isa = PBXProject;
			attributes = {{
				BuildIndependentTargetsInParallel = 1;
				LastSwiftUpdateCheck = 2720;
				LastUpgradeCheck = 2720;
				TargetAttributes = {{
					{I['target']} = {{
						CreatedOnToolsVersion = 27.2;
					}};
					{I['widget']} = {{
						CreatedOnToolsVersion = 27.2;
					}};
				}};
			}};
			buildConfigurationList = {I['projCfgList']};
			developmentRegion = it;
			hasScannedForEncodings = 0;
			knownRegions = (
				it,
				Base,
			);
			mainGroup = {I['main']};
			minimizedProjectReferenceProxies = 1;
			preferredProjectObjectVersion = 77;
			productRefGroup = {I['products']};
			projectDirPath = "";
			projectRoot = "";
			targets = (
				{I['target']},
				{I['widget']},
			);
		}};
/* End PBXProject section */

/* Begin PBXResourcesBuildPhase section */
{phase('resources', 'PBXResourcesBuildPhase', 'Resources')}{phase('wResources', 'PBXResourcesBuildPhase', 'Resources')}/* End PBXResourcesBuildPhase section */

/* Begin PBXSourcesBuildPhase section */
{phase('sources', 'PBXSourcesBuildPhase', 'Sources')}{phase('wSources', 'PBXSourcesBuildPhase', 'Sources')}/* End PBXSourcesBuildPhase section */

/* Begin PBXTargetDependency section */
		{I['dependency']} /* PBXTargetDependency */ = {{
			isa = PBXTargetDependency;
			target = {I['widget']};
			targetProxy = {I['proxy']};
		}};
/* End PBXTargetDependency section */

/* Begin XCBuildConfiguration section */
{cfg('projDebug', 'Debug', PROJ_DEBUG)}{cfg('projRelease', 'Release', PROJ_RELEASE)}{cfg('tgtDebug', 'Debug', APP)}{cfg('tgtRelease', 'Release', APP)}{cfg('wDebug', 'Debug', WIDGET)}{cfg('wRelease', 'Release', WIDGET)}/* End XCBuildConfiguration section */

/* Begin XCConfigurationList section */
{cfglist('projCfgList', 'PBXProject "TasksBridge"', 'projDebug', 'projRelease')}{cfglist('targetCfgList', 'PBXNativeTarget "TasksBridge"', 'tgtDebug', 'tgtRelease')}{cfglist('wCfgList', 'PBXNativeTarget "TasksBridgeWidgets"', 'wDebug', 'wRelease')}/* End XCConfigurationList section */
	}};
	rootObject = {I['project']} /* Project object */;
}}
"""

with open("TasksBridge.xcodeproj/project.pbxproj", "w") as f:
    f.write(pbx)
print("project.pbxproj written")

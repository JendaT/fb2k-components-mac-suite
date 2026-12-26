#!/usr/bin/env ruby
# Generate Xcode project for foo_jl_intake

require 'fileutils'
require 'securerandom'
require_relative '../../../shared/sdk_config'
require_relative '../../../shared/core_sources'

# Generate UUID for Xcode (24 character hex string)
def generate_uuid
  SecureRandom.hex(12).upcase
end

# Project configuration
PROJECT_NAME = "foo_jl_intake"
BUNDLE_ID = "com.foobar2000.foo-jl-intake"
SDK_PATH = Fb2kSdk.path

# Version from shared/version.h (single source of truth)
COMPONENT_VERSION = Fb2kVersions.get("intake")
BUILD_NUMBER = Fb2kVersions.get_build_number("intake")

# Generate all the UUIDs we'll need
uuid_project = generate_uuid
uuid_main_group = generate_uuid
uuid_products_group = generate_uuid
uuid_target = generate_uuid
uuid_native_target = generate_uuid
uuid_build_config_list_project = generate_uuid
uuid_build_config_list_target = generate_uuid
uuid_debug_config_project = generate_uuid
uuid_release_config_project = generate_uuid
uuid_debug_config_target = generate_uuid
uuid_release_config_target = generate_uuid
uuid_sources_build_phase = generate_uuid
uuid_frameworks_build_phase = generate_uuid
uuid_resources_build_phase = generate_uuid
uuid_product = generate_uuid

# Source file groups
uuid_src_group = generate_uuid
uuid_core_group = generate_uuid
uuid_ui_group = generate_uuid
uuid_integration_group = generate_uuid
uuid_resources_group = generate_uuid

# Framework references
uuid_cocoa_framework = generate_uuid
uuid_cocoa_framework_ref = generate_uuid
uuid_quartz_framework = generate_uuid
uuid_quartz_framework_ref = generate_uuid
uuid_security_framework = generate_uuid
uuid_security_framework_ref = generate_uuid
uuid_coreservices_framework = generate_uuid
uuid_coreservices_framework_ref = generate_uuid
uuid_sqlite_lib = generate_uuid
uuid_sqlite_lib_ref = generate_uuid
uuid_compression_lib = generate_uuid
uuid_compression_lib_ref = generate_uuid
uuid_zlib = generate_uuid
uuid_zlib_ref = generate_uuid
uuid_frameworks_group = generate_uuid

# SDK libraries
uuid_sdk_lib = generate_uuid
uuid_sdk_lib_ref = generate_uuid
uuid_helpers_lib = generate_uuid
uuid_helpers_lib_ref = generate_uuid
uuid_component_client_lib = generate_uuid
uuid_component_client_lib_ref = generate_uuid
uuid_shared_lib = generate_uuid
uuid_shared_lib_ref = generate_uuid
uuid_pfc_lib = generate_uuid
uuid_pfc_lib_ref = generate_uuid

# Collect source files
core_files = Dir.glob("src/Core/*.{cpp,h,mm}").map { |f| File.basename(f) }
ui_files = Dir.glob("src/UI/*.{cpp,h,mm}").map { |f| File.basename(f) }
integration_files = Dir.glob("src/Integration/*.{cpp,h,mm}").map { |f| File.basename(f) }

# Collect resource files (XIB, etc.)
resource_files = Dir.glob("Resources/*.xib").map { |f| File.basename(f) }

# Generate UUIDs for all source files
file_uuids = {}
file_ref_uuids = {}

[core_files, ui_files, integration_files].flatten.each do |file|
  file_uuids[file] = generate_uuid
  file_ref_uuids[file] = generate_uuid
end

# Generate UUIDs for resource files
resource_files.each do |file|
  file_uuids[file] = generate_uuid
  file_ref_uuids[file] = generate_uuid
end

# Info.plist UUID
uuid_infoplist = generate_uuid

# The bundled command-line tool (docs/intake-bundled-cli.md): what
# Scripts/build_cli.sh leaves in build/cli, and the licences. One Copy Files
# phase per destination in the bundle; dst is PBXCopyFilesBuildPhase's
# dstSubfolderSpec (1: the bundle itself, 7: its Resources). Every file is
# named, so a changed one is always copied again.
BundledFile = Struct.new(:path, :type, :ref, :build)
bundled_cli_phases = [
  { name: "Bundled CLI", dst: 1, path: "Contents/Helpers", sign: true,
    files: [["build/cli/intake", "compiled.mach-o.executable"]] },
  { name: "Bundled CLI helper scripts", dst: 7, path: "intake/shim", sign: false,
    files: [["build/cli/shim/beets_identify.py", "text.script.python"],
            ["build/cli/shim/tag_io.py", "text.script.python"]] },
  { name: "Bundled CLI version and licences", dst: 7, path: "intake", sign: false,
    files: [["build/cli/cli-version", "text"],
            ["Resources/THIRD-PARTY-NOTICES", "text"]] },
].each do |phase|
  phase[:uuid] = generate_uuid
  phase[:files] = phase[:files].map { |path, type| BundledFile.new(path, type, generate_uuid, generate_uuid) }
end
bundled_files = bundled_cli_phases.flat_map { |phase| phase[:files] }
uuid_bundled_cli_group = generate_uuid
uuid_smoke_build_phase = generate_uuid
# Runs the CLI inside the built bundle, after Xcode signed it again, with the
# scripts inside the bundle. An "error:" line reaches build.sh's output.
smoke_script = <<~'SCRIPT'
  bundle="${TARGET_BUILD_DIR}/${CONTENTS_FOLDER_PATH}"
  "${SRCROOT}/../../tools/intake/scripts/smoke_compiled.sh" "$bundle/Helpers/intake" "$bundle/Resources/intake/shim" || {
    echo "error: the CLI in the built component failed its smoke test"
    exit 1
  }
SCRIPT

puts "Generating Xcode project structure..."
puts "  Core files: #{core_files.join(', ')}"
puts "  UI files: #{ui_files.join(', ')}"
puts "  Integration files: #{integration_files.join(', ')}"
puts "  Resource files: #{resource_files.join(', ')}"

# Create the .xcodeproj bundle
FileUtils.mkdir_p("#{PROJECT_NAME}.xcodeproj")

# Generate project.pbxproj file
pbxproj_content = <<~PBXPROJ
// !$*UTF8*$!
{
	archiveVersion = 1;
	classes = {
	};
	objectVersion = 56;
	objects = {

/* Begin PBXBuildFile section */
PBXPROJ

# Add build file entries for source files
[['Core', core_files], ['UI', ui_files], ['Integration', integration_files]].each do |group, files|
  files.each do |file|
    next if file.end_with?('.h')  # Don't compile headers
    pbxproj_content += "\t\t#{file_uuids[file]} /* #{file} in Sources */ = {isa = PBXBuildFile; fileRef = #{file_ref_uuids[file]} /* #{file} */; };\n"
  end
end

# Add XIB files as resources
resource_files.each do |file|
  pbxproj_content += "\t\t#{file_uuids[file]} /* #{file} in Resources */ = {isa = PBXBuildFile; fileRef = #{file_ref_uuids[file]} /* #{file} */; };\n"
end

# Add frameworks
pbxproj_content += "\t\t#{uuid_cocoa_framework} /* Cocoa.framework in Frameworks */ = {isa = PBXBuildFile; fileRef = #{uuid_cocoa_framework_ref} /* Cocoa.framework */; };\n"
pbxproj_content += "\t\t#{uuid_quartz_framework} /* QuartzCore.framework in Frameworks */ = {isa = PBXBuildFile; fileRef = #{uuid_quartz_framework_ref} /* QuartzCore.framework */; };\n"
pbxproj_content += "\t\t#{uuid_security_framework} /* Security.framework in Frameworks */ = {isa = PBXBuildFile; fileRef = #{uuid_security_framework_ref} /* Security.framework */; };\n"
pbxproj_content += "\t\t#{uuid_coreservices_framework} /* CoreServices.framework in Frameworks */ = {isa = PBXBuildFile; fileRef = #{uuid_coreservices_framework_ref} /* CoreServices.framework */; };\n"
pbxproj_content += "\t\t#{uuid_sqlite_lib} /* libsqlite3.tbd in Frameworks */ = {isa = PBXBuildFile; fileRef = #{uuid_sqlite_lib_ref} /* libsqlite3.tbd */; };\n"
pbxproj_content += "\t\t#{uuid_compression_lib} /* libcompression.tbd in Frameworks */ = {isa = PBXBuildFile; fileRef = #{uuid_compression_lib_ref} /* libcompression.tbd */; };\n"
pbxproj_content += "\t\t#{uuid_zlib} /* libz.tbd in Frameworks */ = {isa = PBXBuildFile; fileRef = #{uuid_zlib_ref} /* libz.tbd */; };\n"

# Add SDK libraries
pbxproj_content += "\t\t#{uuid_sdk_lib} /* libfoobar2000_SDK.a in Frameworks */ = {isa = PBXBuildFile; fileRef = #{uuid_sdk_lib_ref} /* libfoobar2000_SDK.a */; };\n"
pbxproj_content += "\t\t#{uuid_helpers_lib} /* libfoobar2000_SDK_helpers.a in Frameworks */ = {isa = PBXBuildFile; fileRef = #{uuid_helpers_lib_ref} /* libfoobar2000_SDK_helpers.a */; };\n"
pbxproj_content += "\t\t#{uuid_component_client_lib} /* libfoobar2000_component_client.a in Frameworks */ = {isa = PBXBuildFile; fileRef = #{uuid_component_client_lib_ref} /* libfoobar2000_component_client.a */; };\n"
pbxproj_content += "\t\t#{uuid_shared_lib} /* libshared.a in Frameworks */ = {isa = PBXBuildFile; fileRef = #{uuid_shared_lib_ref} /* libshared.a */; };\n"
pbxproj_content += "\t\t#{uuid_pfc_lib} /* libpfc.a in Frameworks */ = {isa = PBXBuildFile; fileRef = #{uuid_pfc_lib_ref} /* libpfc.a */; };\n"

# Add the bundled CLI's files
bundled_cli_phases.each do |phase|
  phase[:files].each do |file|
    name = File.basename(file.path)
    settings = phase[:sign] ? " settings = {ATTRIBUTES = (CodeSignOnCopy, ); };" : ""
    pbxproj_content += "\t\t#{file.build} /* #{name} in #{phase[:name]} */ = {isa = PBXBuildFile; fileRef = #{file.ref} /* #{name} */;#{settings} };\n"
  end
end

pbxproj_content += <<~PBXPROJ
/* End PBXBuildFile section */

/* Begin PBXCopyFilesBuildPhase section */
PBXPROJ

bundled_cli_phases.each do |phase|
  pbxproj_content += "\t\t#{phase[:uuid]} /* #{phase[:name]} */ = {\n"
  pbxproj_content += "\t\t\tisa = PBXCopyFilesBuildPhase;\n"
  pbxproj_content += "\t\t\tbuildActionMask = 2147483647;\n"
  pbxproj_content += "\t\t\tdstPath = \"#{phase[:path]}\";\n"
  pbxproj_content += "\t\t\tdstSubfolderSpec = #{phase[:dst]};\n"
  pbxproj_content += "\t\t\tfiles = (\n"
  phase[:files].each do |file|
    pbxproj_content += "\t\t\t\t#{file.build} /* #{File.basename(file.path)} in #{phase[:name]} */,\n"
  end
  pbxproj_content += "\t\t\t);\n"
  pbxproj_content += "\t\t\tname = \"#{phase[:name]}\";\n"
  pbxproj_content += "\t\t\trunOnlyForDeploymentPostprocessing = 0;\n"
  pbxproj_content += "\t\t};\n"
end

pbxproj_content += <<~PBXPROJ
/* End PBXCopyFilesBuildPhase section */

/* Begin PBXFileReference section */
PBXPROJ

# Add file references for source files
[['Core', core_files], ['UI', ui_files], ['Integration', integration_files]].each do |group, files|
  files.each do |file|
    file_type = if file.end_with?('.h')
      'sourcecode.c.h'
    elsif file.end_with?('.mm')
      'sourcecode.cpp.objcpp'
    elsif file.end_with?('.cpp')
      'sourcecode.cpp.cpp'
    else
      'text'
    end

    pbxproj_content += "\t\t#{file_ref_uuids[file]} /* #{file} */ = {isa = PBXFileReference; lastKnownFileType = #{file_type}; path = #{file}; sourceTree = \"<group>\"; };\n"
  end
end

# Add XIB file references
resource_files.each do |file|
  pbxproj_content += "\t\t#{file_ref_uuids[file]} /* #{file} */ = {isa = PBXFileReference; lastKnownFileType = file.xib; path = #{file}; sourceTree = \"<group>\"; };\n"
end

# Add product reference
pbxproj_content += "\t\t#{uuid_product} /* #{PROJECT_NAME}.component */ = {isa = PBXFileReference; explicitFileType = wrapper.cfbundle; includeInIndex = 0; path = #{PROJECT_NAME}.component; sourceTree = BUILT_PRODUCTS_DIR; };\n"

# Add Info.plist reference
pbxproj_content += "\t\t#{uuid_infoplist} /* Info.plist */ = {isa = PBXFileReference; lastKnownFileType = text.plist.xml; path = Info.plist; sourceTree = \"<group>\"; };\n"

# Add framework references
pbxproj_content += "\t\t#{uuid_cocoa_framework_ref} /* Cocoa.framework */ = {isa = PBXFileReference; lastKnownFileType = wrapper.framework; name = Cocoa.framework; path = System/Library/Frameworks/Cocoa.framework; sourceTree = SDKROOT; };\n"
pbxproj_content += "\t\t#{uuid_quartz_framework_ref} /* QuartzCore.framework */ = {isa = PBXFileReference; lastKnownFileType = wrapper.framework; name = QuartzCore.framework; path = System/Library/Frameworks/QuartzCore.framework; sourceTree = SDKROOT; };\n"
pbxproj_content += "\t\t#{uuid_security_framework_ref} /* Security.framework */ = {isa = PBXFileReference; lastKnownFileType = wrapper.framework; name = Security.framework; path = System/Library/Frameworks/Security.framework; sourceTree = SDKROOT; };\n"
# CoreServices: FSEvents for the sidecar watcher (IntakeWatchStreams, PLAN.md B4)
pbxproj_content += "\t\t#{uuid_coreservices_framework_ref} /* CoreServices.framework */ = {isa = PBXFileReference; lastKnownFileType = wrapper.framework; name = CoreServices.framework; path = System/Library/Frameworks/CoreServices.framework; sourceTree = SDKROOT; };\n"
pbxproj_content += "\t\t#{uuid_sqlite_lib_ref} /* libsqlite3.tbd */ = {isa = PBXFileReference; lastKnownFileType = \"sourcecode.text-based-dylib-definition\"; name = libsqlite3.tbd; path = usr/lib/libsqlite3.tbd; sourceTree = SDKROOT; };\n"
pbxproj_content += "\t\t#{uuid_compression_lib_ref} /* libcompression.tbd */ = {isa = PBXFileReference; lastKnownFileType = \"sourcecode.text-based-dylib-definition\"; name = libcompression.tbd; path = usr/lib/libcompression.tbd; sourceTree = SDKROOT; };\n"
pbxproj_content += "\t\t#{uuid_zlib_ref} /* libz.tbd */ = {isa = PBXFileReference; lastKnownFileType = \"sourcecode.text-based-dylib-definition\"; name = libz.tbd; path = usr/lib/libz.tbd; sourceTree = SDKROOT; };\n"

# Add SDK library references
pbxproj_content += "\t\t#{uuid_sdk_lib_ref} /* libfoobar2000_SDK.a */ = {isa = PBXFileReference; lastKnownFileType = archive.ar; name = libfoobar2000_SDK.a; path = \"#{SDK_PATH}/foobar2000/SDK/build/Release/libfoobar2000_SDK.a\"; sourceTree = \"<group>\"; };\n"
pbxproj_content += "\t\t#{uuid_helpers_lib_ref} /* libfoobar2000_SDK_helpers.a */ = {isa = PBXFileReference; lastKnownFileType = archive.ar; name = libfoobar2000_SDK_helpers.a; path = \"#{SDK_PATH}/foobar2000/helpers/build/Release/libfoobar2000_SDK_helpers.a\"; sourceTree = \"<group>\"; };\n"
pbxproj_content += "\t\t#{uuid_component_client_lib_ref} /* libfoobar2000_component_client.a */ = {isa = PBXFileReference; lastKnownFileType = archive.ar; name = libfoobar2000_component_client.a; path = \"#{SDK_PATH}/foobar2000/foobar2000_component_client/build/Release/libfoobar2000_component_client.a\"; sourceTree = \"<group>\"; };\n"
pbxproj_content += "\t\t#{uuid_shared_lib_ref} /* libshared.a */ = {isa = PBXFileReference; lastKnownFileType = archive.ar; name = libshared.a; path = \"#{SDK_PATH}/foobar2000/shared/build/Release/libshared.a\"; sourceTree = \"<group>\"; };\n"
pbxproj_content += "\t\t#{uuid_pfc_lib_ref} /* libpfc.a */ = {isa = PBXFileReference; lastKnownFileType = archive.ar; name = \"libpfc.a\"; path = \"#{SDK_PATH}/pfc/build/Release/libpfc.a\"; sourceTree = \"<group>\"; };\n"

# Add the bundled CLI's file references
bundled_files.each do |file|
  pbxproj_content += "\t\t#{file.ref} /* #{File.basename(file.path)} */ = {isa = PBXFileReference; lastKnownFileType = \"#{file.type}\"; name = \"#{File.basename(file.path)}\"; path = \"#{file.path}\"; sourceTree = SOURCE_ROOT; };\n"
end

pbxproj_content += <<~PBXPROJ
/* End PBXFileReference section */

/* Begin PBXFrameworksBuildPhase section */
		#{uuid_frameworks_build_phase} /* Frameworks */ = {
			isa = PBXFrameworksBuildPhase;
			buildActionMask = 2147483647;
			files = (
				#{uuid_cocoa_framework} /* Cocoa.framework in Frameworks */,
				#{uuid_quartz_framework} /* QuartzCore.framework in Frameworks */,
				#{uuid_security_framework} /* Security.framework in Frameworks */,
				#{uuid_coreservices_framework} /* CoreServices.framework in Frameworks */,
				#{uuid_sqlite_lib} /* libsqlite3.tbd in Frameworks */,
				#{uuid_compression_lib} /* libcompression.tbd in Frameworks */,
				#{uuid_zlib} /* libz.tbd in Frameworks */,
				#{uuid_sdk_lib} /* libfoobar2000_SDK.a in Frameworks */,
				#{uuid_helpers_lib} /* libfoobar2000_SDK_helpers.a in Frameworks */,
				#{uuid_component_client_lib} /* libfoobar2000_component_client.a in Frameworks */,
				#{uuid_shared_lib} /* libshared.a in Frameworks */,
				#{uuid_pfc_lib} /* libpfc.a in Frameworks */,
			);
			runOnlyForDeploymentPostprocessing = 0;
		};
/* End PBXFrameworksBuildPhase section */

/* Begin PBXGroup section */
		#{uuid_project} = {
			isa = PBXGroup;
			children = (
				#{uuid_src_group} /* src */,
				#{uuid_resources_group} /* Resources */,
				#{uuid_bundled_cli_group} /* Bundled CLI */,
				#{uuid_frameworks_group} /* Frameworks */,
				#{uuid_products_group} /* Products */,
			);
			sourceTree = "<group>";
		};
		#{uuid_src_group} /* src */ = {
			isa = PBXGroup;
			children = (
				#{uuid_core_group} /* Core */,
				#{uuid_ui_group} /* UI */,
				#{uuid_integration_group} /* Integration */,
			);
			path = src;
			sourceTree = "<group>";
		};
		#{uuid_core_group} /* Core */ = {
			isa = PBXGroup;
			children = (
PBXPROJ

core_files.each do |file|
  pbxproj_content += "\t\t\t\t#{file_ref_uuids[file]} /* #{file} */,\n"
end

pbxproj_content += <<~PBXPROJ
			);
			path = Core;
			sourceTree = "<group>";
		};
		#{uuid_ui_group} /* UI */ = {
			isa = PBXGroup;
			children = (
PBXPROJ

ui_files.each do |file|
  pbxproj_content += "\t\t\t\t#{file_ref_uuids[file]} /* #{file} */,\n"
end

pbxproj_content += <<~PBXPROJ
			);
			path = UI;
			sourceTree = "<group>";
		};
		#{uuid_integration_group} /* Integration */ = {
			isa = PBXGroup;
			children = (
PBXPROJ

integration_files.each do |file|
  pbxproj_content += "\t\t\t\t#{file_ref_uuids[file]} /* #{file} */,\n"
end

pbxproj_content += <<~PBXPROJ
			);
			path = Integration;
			sourceTree = "<group>";
		};
		#{uuid_resources_group} /* Resources */ = {
			isa = PBXGroup;
			children = (
				#{uuid_infoplist} /* Info.plist */,
PBXPROJ

resource_files.each do |file|
  pbxproj_content += "\t\t\t\t#{file_ref_uuids[file]} /* #{file} */,\n"
end

pbxproj_content += <<~PBXPROJ
			);
			path = Resources;
			sourceTree = "<group>";
		};
		#{uuid_bundled_cli_group} /* Bundled CLI */ = {
			isa = PBXGroup;
			children = (
PBXPROJ

bundled_files.each do |file|
  pbxproj_content += "\t\t\t\t#{file.ref} /* #{File.basename(file.path)} */,\n"
end

pbxproj_content += <<~PBXPROJ
			);
			name = "Bundled CLI";
			sourceTree = "<group>";
		};
		#{uuid_frameworks_group} /* Frameworks */ = {
			isa = PBXGroup;
			children = (
				#{uuid_cocoa_framework_ref} /* Cocoa.framework */,
				#{uuid_quartz_framework_ref} /* QuartzCore.framework */,
				#{uuid_security_framework_ref} /* Security.framework */,
				#{uuid_coreservices_framework_ref} /* CoreServices.framework */,
				#{uuid_sqlite_lib_ref} /* libsqlite3.tbd */,
				#{uuid_compression_lib_ref} /* libcompression.tbd */,
				#{uuid_zlib_ref} /* libz.tbd */,
				#{uuid_sdk_lib_ref} /* libfoobar2000_SDK.a */,
				#{uuid_helpers_lib_ref} /* libfoobar2000_SDK_helpers.a */,
				#{uuid_component_client_lib_ref} /* libfoobar2000_component_client.a */,
				#{uuid_shared_lib_ref} /* libshared.a */,
				#{uuid_pfc_lib_ref} /* libpfc.a */,
			);
			name = Frameworks;
			sourceTree = "<group>";
		};
		#{uuid_products_group} /* Products */ = {
			isa = PBXGroup;
			children = (
				#{uuid_product} /* #{PROJECT_NAME}.component */,
			);
			name = Products;
			sourceTree = "<group>";
		};
/* End PBXGroup section */

/* Begin PBXNativeTarget section */
		#{uuid_native_target} /* #{PROJECT_NAME} */ = {
			isa = PBXNativeTarget;
			buildConfigurationList = #{uuid_build_config_list_target} /* Build configuration list for PBXNativeTarget "#{PROJECT_NAME}" */;
			buildPhases = (
				#{uuid_sources_build_phase} /* Sources */,
				#{uuid_frameworks_build_phase} /* Frameworks */,
				#{uuid_resources_build_phase} /* Resources */,
PBXPROJ

bundled_cli_phases.each do |phase|
  pbxproj_content += "\t\t\t\t#{phase[:uuid]} /* #{phase[:name]} */,\n"
end

pbxproj_content += <<~PBXPROJ
				#{uuid_smoke_build_phase} /* Smoke test of the bundled CLI */,
			);
			buildRules = (
			);
			dependencies = (
			);
			name = #{PROJECT_NAME};
			productName = #{PROJECT_NAME};
			productReference = #{uuid_product} /* #{PROJECT_NAME}.component */;
			productType = "com.apple.product-type.bundle";
		};
/* End PBXNativeTarget section */

/* Begin PBXProject section */
		#{uuid_target} /* Project object */ = {
			isa = PBXProject;
			attributes = {
				BuildIndependentTargetsInParallel = 1;
				LastUpgradeCheck = 1500;
				TargetAttributes = {
					#{uuid_native_target} = {
						CreatedOnToolsVersion = 15.0;
					};
				};
			};
			buildConfigurationList = #{uuid_build_config_list_project} /* Build configuration list for PBXProject "#{PROJECT_NAME}" */;
			compatibilityVersion = "Xcode 14.0";
			developmentRegion = en;
			hasScannedForEncodings = 0;
			knownRegions = (
				en,
				Base,
			);
			mainGroup = #{uuid_project};
			productRefGroup = #{uuid_products_group} /* Products */;
			projectDirPath = "";
			projectRoot = "";
			targets = (
				#{uuid_native_target} /* #{PROJECT_NAME} */,
			);
		};
/* End PBXProject section */

/* Begin PBXResourcesBuildPhase section */
		#{uuid_resources_build_phase} /* Resources */ = {
			isa = PBXResourcesBuildPhase;
			buildActionMask = 2147483647;
			files = (
PBXPROJ

# Add XIB files to resources
resource_files.each do |file|
  pbxproj_content += "\t\t\t\t#{file_uuids[file]} /* #{file} in Resources */,\n"
end

pbxproj_content += <<~PBXPROJ
			);
			runOnlyForDeploymentPostprocessing = 0;
		};
/* End PBXResourcesBuildPhase section */

/* Begin PBXShellScriptBuildPhase section */
PBXPROJ

pbxproj_content += "\t\t#{uuid_smoke_build_phase} /* Smoke test of the bundled CLI */ = {\n"
pbxproj_content += "\t\t\tisa = PBXShellScriptBuildPhase;\n"
pbxproj_content += "\t\t\talwaysOutOfDate = 1;\n"
pbxproj_content += "\t\t\tbuildActionMask = 2147483647;\n"
pbxproj_content += "\t\t\tfiles = (\n\t\t\t);\n"
pbxproj_content += "\t\t\tinputPaths = (\n\t\t\t);\n"
pbxproj_content += "\t\t\tname = \"Smoke test of the bundled CLI\";\n"
pbxproj_content += "\t\t\toutputPaths = (\n\t\t\t);\n"
pbxproj_content += "\t\t\trunOnlyForDeploymentPostprocessing = 0;\n"
pbxproj_content += "\t\t\tshellPath = /bin/bash;\n"
pbxproj_content += "\t\t\tshellScript = #{smoke_script.inspect};\n"
pbxproj_content += "\t\t};\n"

pbxproj_content += <<~PBXPROJ
/* End PBXShellScriptBuildPhase section */

/* Begin PBXSourcesBuildPhase section */
		#{uuid_sources_build_phase} /* Sources */ = {
			isa = PBXSourcesBuildPhase;
			buildActionMask = 2147483647;
			files = (
PBXPROJ

# Add all source files (not headers) to sources build phase
[['Core', core_files], ['UI', ui_files], ['Integration', integration_files]].each do |group, files|
  files.each do |file|
    next if file.end_with?('.h')
    pbxproj_content += "\t\t\t\t#{file_uuids[file]} /* #{file} in Sources */,\n"
  end
end

pbxproj_content += <<~PBXPROJ
			);
			runOnlyForDeploymentPostprocessing = 0;
		};
/* End PBXSourcesBuildPhase section */

/* Begin XCBuildConfiguration section */
		#{uuid_debug_config_project} /* Debug */ = {
			isa = XCBuildConfiguration;
			buildSettings = {
				ALWAYS_SEARCH_USER_PATHS = NO;
				CLANG_ANALYZER_NONNULL = YES;
				CLANG_CXX_LANGUAGE_STANDARD = "gnu++20";
				CLANG_ENABLE_OBJC_ARC = YES;
				CLANG_WARN_BLOCK_CAPTURE_AUTORELEASING = YES;
				CLANG_WARN_BOOL_CONVERSION = YES;
				CLANG_WARN_COMMA = YES;
				CLANG_WARN_CONSTANT_CONVERSION = YES;
				CLANG_WARN_DEPRECATED_OBJC_IMPLEMENTATIONS = YES;
				CLANG_WARN_DIRECT_OBJC_ISA_USAGE = YES_ERROR;
				CLANG_WARN_EMPTY_BODY = YES;
				CLANG_WARN_ENUM_CONVERSION = YES;
				CLANG_WARN_INT_CONVERSION = YES;
				CLANG_WARN_NON_LITERAL_NULL_CONVERSION = YES;
				CLANG_WARN_OBJC_LITERAL_CONVERSION = YES;
				CLANG_WARN_QUOTED_INCLUDE_IN_FRAMEWORK_HEADER = YES;
				CLANG_WARN_RANGE_LOOP_ANALYSIS = YES;
				CLANG_WARN_SUSPICIOUS_MOVE = YES;
				COPY_PHASE_STRIP = NO;
				DEBUG_INFORMATION_FORMAT = dwarf;
				ENABLE_STRICT_OBJC_MSGSEND = YES;
				ENABLE_TESTABILITY = YES;
				GCC_C_LANGUAGE_STANDARD = gnu11;
				GCC_DYNAMIC_NO_PIC = NO;
				GCC_NO_COMMON_BLOCKS = YES;
				GCC_OPTIMIZATION_LEVEL = 0;
				GCC_PREPROCESSOR_DEFINITIONS = (
					"DEBUG=1",
					"$(inherited)",
				);
				GCC_WARN_64_TO_32_BIT_CONVERSION = YES;
				GCC_WARN_ABOUT_RETURN_TYPE = YES_ERROR;
				GCC_WARN_UNINITIALIZED_AUTOS = YES_AGGRESSIVE;
				GCC_WARN_UNUSED_FUNCTION = YES;
				GCC_WARN_UNUSED_VARIABLE = YES;
				MACOSX_DEPLOYMENT_TARGET = 13.0;
				MTL_ENABLE_DEBUG_INFO = INCLUDE_SOURCE;
				ONLY_ACTIVE_ARCH = YES;
				SDKROOT = macosx;
			};
			name = Debug;
		};
		#{uuid_release_config_project} /* Release */ = {
			isa = XCBuildConfiguration;
			buildSettings = {
				ALWAYS_SEARCH_USER_PATHS = NO;
				CLANG_ANALYZER_NONNULL = YES;
				CLANG_CXX_LANGUAGE_STANDARD = "gnu++20";
				CLANG_ENABLE_OBJC_ARC = YES;
				CLANG_WARN_BLOCK_CAPTURE_AUTORELEASING = YES;
				CLANG_WARN_BOOL_CONVERSION = YES;
				CLANG_WARN_COMMA = YES;
				CLANG_WARN_CONSTANT_CONVERSION = YES;
				CLANG_WARN_DEPRECATED_OBJC_IMPLEMENTATIONS = YES;
				CLANG_WARN_DIRECT_OBJC_ISA_USAGE = YES_ERROR;
				CLANG_WARN_EMPTY_BODY = YES;
				CLANG_WARN_ENUM_CONVERSION = YES;
				CLANG_WARN_INT_CONVERSION = YES;
				CLANG_WARN_NON_LITERAL_NULL_CONVERSION = YES;
				CLANG_WARN_OBJC_LITERAL_CONVERSION = YES;
				CLANG_WARN_QUOTED_INCLUDE_IN_FRAMEWORK_HEADER = YES;
				CLANG_WARN_RANGE_LOOP_ANALYSIS = YES;
				CLANG_WARN_SUSPICIOUS_MOVE = YES;
				COPY_PHASE_STRIP = NO;
				DEBUG_INFORMATION_FORMAT = "dwarf-with-dsym";
				ENABLE_NS_ASSERTIONS = NO;
				ENABLE_STRICT_OBJC_MSGSEND = YES;
				GCC_C_LANGUAGE_STANDARD = gnu11;
				GCC_NO_COMMON_BLOCKS = YES;
				GCC_WARN_64_TO_32_BIT_CONVERSION = YES;
				GCC_WARN_ABOUT_RETURN_TYPE = YES_ERROR;
				GCC_WARN_UNINITIALIZED_AUTOS = YES_AGGRESSIVE;
				GCC_WARN_UNUSED_FUNCTION = YES;
				GCC_WARN_UNUSED_VARIABLE = YES;
				MACOSX_DEPLOYMENT_TARGET = 13.0;
				MTL_ENABLE_DEBUG_INFO = NO;
				SDKROOT = macosx;
			};
			name = Release;
		};
		#{uuid_debug_config_target} /* Debug */ = {
			isa = XCBuildConfiguration;
			buildSettings = {
				CODE_SIGN_STYLE = Automatic;
				COMBINE_HIDPI_IMAGES = YES;
				CURRENT_PROJECT_VERSION = #{BUILD_NUMBER};
				GENERATE_INFOPLIST_FILE = NO;
				INFOPLIST_FILE = Resources/Info.plist;
				INFOPLIST_KEY_NSHumanReadableCopyright = "";
				INFOPLIST_KEY_NSPrincipalClass = "";
				INSTALL_PATH = "$(LOCAL_LIBRARY_DIR)/Bundles";
				MARKETING_VERSION = #{COMPONENT_VERSION};
				PRODUCT_BUNDLE_IDENTIFIER = #{BUNDLE_ID};
				PRODUCT_NAME = "$(TARGET_NAME)";
				SKIP_INSTALL = YES;
				WRAPPER_EXTENSION = component;
				GCC_PREFIX_HEADER = src/Prefix.pch;
				GCC_PRECOMPILE_PREFIX_HEADER = YES;
				HEADER_SEARCH_PATHS = (
					"$(PROJECT_DIR)/#{SDK_PATH}",
					"$(PROJECT_DIR)/#{SDK_PATH}/foobar2000",
					"$(PROJECT_DIR)/#{SDK_PATH}/pfc",
				);
				LIBRARY_SEARCH_PATHS = (
					"$(PROJECT_DIR)/#{SDK_PATH}/foobar2000/SDK/build/Release",
					"$(PROJECT_DIR)/#{SDK_PATH}/foobar2000/helpers/build/Release",
					"$(PROJECT_DIR)/#{SDK_PATH}/foobar2000/foobar2000_component_client/build/Release",
					"$(PROJECT_DIR)/#{SDK_PATH}/foobar2000/shared/build/Release",
					"$(PROJECT_DIR)/#{SDK_PATH}/pfc/build/Release",
				);
			};
			name = Debug;
		};
		#{uuid_release_config_target} /* Release */ = {
			isa = XCBuildConfiguration;
			buildSettings = {
				CODE_SIGN_STYLE = Automatic;
				COMBINE_HIDPI_IMAGES = YES;
				CURRENT_PROJECT_VERSION = #{BUILD_NUMBER};
				GENERATE_INFOPLIST_FILE = NO;
				INFOPLIST_FILE = Resources/Info.plist;
				INFOPLIST_KEY_NSHumanReadableCopyright = "";
				INFOPLIST_KEY_NSPrincipalClass = "";
				INSTALL_PATH = "$(LOCAL_LIBRARY_DIR)/Bundles";
				MARKETING_VERSION = #{COMPONENT_VERSION};
				PRODUCT_BUNDLE_IDENTIFIER = #{BUNDLE_ID};
				PRODUCT_NAME = "$(TARGET_NAME)";
				SKIP_INSTALL = YES;
				/* Debug symbols (which hold the build machine's paths) stay in the dSYM. */
				DEPLOYMENT_POSTPROCESSING = YES;
				STRIP_INSTALLED_PRODUCT = YES;
				STRIP_STYLE = debugging;
				WRAPPER_EXTENSION = component;
				GCC_PREFIX_HEADER = src/Prefix.pch;
				GCC_PRECOMPILE_PREFIX_HEADER = YES;
				HEADER_SEARCH_PATHS = (
					"$(PROJECT_DIR)/#{SDK_PATH}",
					"$(PROJECT_DIR)/#{SDK_PATH}/foobar2000",
					"$(PROJECT_DIR)/#{SDK_PATH}/pfc",
				);
				LIBRARY_SEARCH_PATHS = (
					"$(PROJECT_DIR)/#{SDK_PATH}/foobar2000/SDK/build/Release",
					"$(PROJECT_DIR)/#{SDK_PATH}/foobar2000/helpers/build/Release",
					"$(PROJECT_DIR)/#{SDK_PATH}/foobar2000/foobar2000_component_client/build/Release",
					"$(PROJECT_DIR)/#{SDK_PATH}/foobar2000/shared/build/Release",
					"$(PROJECT_DIR)/#{SDK_PATH}/pfc/build/Release",
				);
			};
			name = Release;
		};
/* End XCBuildConfiguration section */

/* Begin XCConfigurationList section */
		#{uuid_build_config_list_project} /* Build configuration list for PBXProject "#{PROJECT_NAME}" */ = {
			isa = XCConfigurationList;
			buildConfigurations = (
				#{uuid_debug_config_project} /* Debug */,
				#{uuid_release_config_project} /* Release */,
			);
			defaultConfigurationIsVisible = 0;
			defaultConfigurationName = Release;
		};
		#{uuid_build_config_list_target} /* Build configuration list for PBXNativeTarget "#{PROJECT_NAME}" */ = {
			isa = XCConfigurationList;
			buildConfigurations = (
				#{uuid_debug_config_target} /* Debug */,
				#{uuid_release_config_target} /* Release */,
			);
			defaultConfigurationIsVisible = 0;
			defaultConfigurationName = Release;
		};
/* End XCConfigurationList section */
	};
	rootObject = #{uuid_target} /* Project object */;
}
PBXPROJ

# Write the project file
File.write("#{PROJECT_NAME}.xcodeproj/project.pbxproj", CoreSources.add_to(pbxproj_content, "intake"))

puts ""
puts "Xcode project generated successfully!"
puts "   Project: #{PROJECT_NAME}.xcodeproj"
puts "   Target: #{PROJECT_NAME}"
puts "   Product: #{PROJECT_NAME}.component"
puts ""
puts "Next steps:"
puts "   1. Build SDK libraries (if not already done)"
puts "   2. Open #{PROJECT_NAME}.xcodeproj in Xcode"
puts "   3. Build (Cmd+B)"

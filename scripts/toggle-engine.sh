#!/bin/bash
# 切换 sing-box 内核：on / off
#
# off = 移除 XCFramework 引用，得到许可证干净的构建（MIT，可上 App Store / TestFlight）
# on  = 恢复引用，得到全协议构建（链接 GPL-3.0 的 sing-box，不可上 App Store）
#
# 用法: ./scripts/toggle-engine.sh off|on
set -euo pipefail

MODE="${1:-}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PBX="$ROOT/SwiftRocket/SwiftRocket.xcodeproj/project.pbxproj"

if [ ! -f "$PBX" ]; then
  echo "找不到工程文件: $PBX"
  exit 1
fi

python3 - "$PBX" "$MODE" <<'PY'
import sys, pathlib

pbx = pathlib.Path(sys.argv[1])
mode = sys.argv[2]
text = pbx.read_text()

FREF = "CC0000000000000000000036"
BFILE = "CC0000000000000000000056"
MARK = "SINGBOX_TOGGLE_MANAGED"

if mode == "off":
    lines = text.splitlines(keepends=True)
    kept = [
        line for line in lines
        if not (FREF in line and "SingBox.xcframework" in line)
        and not (BFILE in line and "SingBox.xcframework" in line)
    ]
    if len(kept) == len(lines):
        print("already off")
    else:
        pbx.write_text("".join(kept))
        print(f"removed {len(lines) - len(kept)} lines → engine off")
elif mode == "on":
    if FREF in text:
        print("already on")
        sys.exit(0)
    ref = (f'\t\t{FREF} /* SingBox.xcframework */ = {{isa = PBXFileReference; '
           f'lastKnownFileType = wrapper.xcframework; path = Frameworks/SingBox.xcframework; '
           f'sourceTree = SOURCE_ROOT; }};\n')
    build = (f'\t\t{BFILE} /* SingBox.xcframework in Frameworks */ = {{isa = PBXBuildFile; '
             f'fileRef = {FREF} /* SingBox.xcframework */; }};\n')
    text = text.replace("/* End PBXFileReference section */", ref + "/* End PBXFileReference section */")
    text = text.replace("/* End PBXBuildFile section */", build + "/* End PBXBuildFile section */")
    text = text.replace("\t\t\t\tCC0000000000000000000038 /* SingBoxEngine.swift */,",
                        f"\t\t\t\tCC0000000000000000000038 /* SingBoxEngine.swift */,\n\t\t\t\t{FREF} /* SingBox.xcframework */,")
    text = text.replace("CC000000000000000000000E /* Frameworks */ = {\n\t\t\tisa = PBXFrameworksBuildPhase;\n\t\t\tbuildActionMask = 2147483647;\n\t\t\tfiles = (\n",
                        "CC000000000000000000000E /* Frameworks */ = {\n\t\t\tisa = PBXFrameworksBuildPhase;\n\t\t\tbuildActionMask = 2147483647;\n\t\t\tfiles = (\n"
                        f"\t\t\t\t{BFILE} /* SingBox.xcframework in Frameworks */,\n")
    pbx.write_text(text)
    print("engine on")
else:
    print("用法: toggle-engine.sh on|off")
    sys.exit(1)
PY

# 语法自检
xcodebuild -list -project "$ROOT/SwiftRocket/SwiftRocket.xcodeproj" >/dev/null 2>&1 \
  || { echo "工程文件已损坏！请 git checkout 恢复"; exit 1; }
echo "工程文件校验通过"

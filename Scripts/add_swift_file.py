#!/usr/bin/env python3
"""Register a new Swift file in the hand-written project.pbxproj.
usage: add_swift_file.py <NewFile.swift> <SiblingFile.swift>   (sibling is already in the same group + target)
IDs: A1xxxx (build file) / A2xxxx (file ref), next free number."""
import re, sys
P = "iPhoneSensors/iPhoneSensors.xcodeproj/project.pbxproj"
new, sib = sys.argv[1], sys.argv[2]
s = open(P).read()
nums = [int(x) for x in re.findall(r"\bA[12]0(\d{3})\b", s)]
n = max(nums) + 1
b, f = f"A10{n:03d}", f"A20{n:03d}"
out = []
for line in s.split("\n"):
    out.append(line)
    if sib in line and "isa = PBXBuildFile" in line:
        out.append(f"\t\t{b} /* {new} in Sources */ = {{isa = PBXBuildFile; fileRef = {f} /* {new} */; }};")
    elif sib in line and "isa = PBXFileReference" in line:
        out.append(f"\t\t{f} /* {new} */ = {{isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = {new}; sourceTree = \"<group>\"; }};")
    elif re.match(rf"\s*A20\d+ /\* {re.escape(sib)} \*/,$", line):
        out.append(re.match(r"\s*", line).group(0) + f"{f} /* {new} */,")
    elif re.match(rf"\s*A10\d+ /\* {re.escape(sib)} in Sources \*/,$", line):
        out.append(re.match(r"\s*", line).group(0) + f"{b} /* {new} in Sources */,")
open(P, "w").write("\n".join(out))
print("added", new, b, f)

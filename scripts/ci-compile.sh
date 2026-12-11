#!/bin/bash
# Compiles HCC.SourceControl (and the test driver) in the USER namespace of a running IRIS
# container whose /home/irisowner/repo is this repository. Exits 1 on any error.
#
#   scripts/ci-compile.sh <container>
set -e
C="${1:-iris}"
OUT=$(docker exec -i "$C" iris session iris -U USER <<'X'
set ok=1,sc=##class(%MessageDictionary).Import("/home/irisowner/repo/HCCSourceControl-en.xml") if 'sc set ok=0 do $system.Status.DisplayError(sc)
set sc=##class(%MessageDictionary).GenerateInclude("HCC.SourceControl.Errors","-d","HCCSourceControl",1) if 'sc set ok=0 do $system.Status.DisplayError(sc)
set sc=$system.OBJ.LoadDir("/home/irisowner/repo/src","ck-d",.err,1) if 'sc set ok=0 do $system.Status.DisplayError(sc)
set sc=$system.OBJ.Load("/home/irisowner/repo/tests/hccscdrive.mac","ck-d") if 'sc set ok=0 do $system.Status.DisplayError(sc)
set sc=$system.OBJ.Load("/home/irisowner/repo/tests/Probe.cls","ck-d") if 'sc set ok=0 do $system.Status.DisplayError(sc)
for c="Hooks","UI","Utils" if '##class(%Dictionary.CompiledClass).%ExistsId("HCC.SourceControl."_c) set ok=0 write !,"not compiled: HCC.SourceControl.",c
write !,$select(ok:"CI-COMPILE-OK",1:"CI-COMPILE-FAILED"),!
halt
X
)
echo "$OUT"
echo "$OUT" | grep -q 'CI-COMPILE-OK'

#!/bin/zsh
# Works the real window with the scripts in this folder and reports every check that fails.
# The window needs to stay in front, so leave the mouse alone for the minute and a half this takes.
#
#   Tests/Robot/run.sh               all of them
#   Tests/Robot/run.sh polygon       only one
set -uo pipefail
cd "${0:A:h}/../.."
swift build -c release -Xswiftc -enable-testing --product GarabatoRobot | tail -1 || exit 1
work=$(mktemp -d)
trap 'rm -rf $work' EXIT
failed=0
for name in ${@:-Tests/Robot/*.jsonl(:t:r)}; do
  mkdir -p $work/$name
  GARABATO_HOME=$work/$name ROBOT_SHOTS=$work ROBOT_LIMIT=60 ROBOT_SCRIPT=Tests/Robot/$name.jsonl \
    .build/release/GarabatoRobot -AppleLanguages "(en)" > $work/$name.txt 2>&1 || failed=1
  print "$name: $(tail -1 $work/$name.txt)"
  grep FAILED $work/$name.txt | grep -v "^robot:" || true
done
exit $failed

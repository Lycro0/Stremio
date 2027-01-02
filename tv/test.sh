#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
android=${ANDROID_JAR:-"$ANDROID_HOME/platforms/android-35/android.jar"}
if [[ ! -s build/json.jar ]]; then
  curl -fsSL --retry 3 https://repo.maven.apache.org/maven2/org/json/json/20240303/json-20240303.jar -o build/json.jar
fi
echo "3cf6cd6892e32e2b4c1c39e0f52f5248a2f5b37646fdfbb79a66b46b618414ed  build/json.jar" | sha256sum -c -
mkdir -p build/test
java -jar build/ecj.jar -1.8 -encoding UTF-8 -classpath "build/json.jar:$android" -d build/test src/net/lycro/stremio/tv/{Account,Updates,Catalog,TVPlayback,VideoPolicy,HeroDeck,Scrub,Captions,CatalogCursor,Browsing,TitleScores,OfflineFile}.java tests/TVTests.java tests/AccountFlow.java
java -cp "build/test:build/json.jar:$android" net.lycro.stremio.tv.TVTests

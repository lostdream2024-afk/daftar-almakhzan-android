#!/usr/bin/env bash
set -euo pipefail

SITE_URL="https://stock-cycle-keeper.lovable.app"
APP_NAME="دفتر المخزن"
APP_ID="com.ahmedtarek.daftaralmakhzan"

node -v; npm -v; java -version 2>&1 | head -2

npm init -y >/dev/null 2>&1
npm i --no-audit --no-fund @capacitor/core@6 @capacitor/cli@6 @capacitor/android@6 @capacitor/push-notifications@6 sharp@0.33.5

mkdir -p www
printf '%s' '<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>دفتر المخزن</title></head><body style="background:#f7f4ec"></body></html>' > www/index.html

npx cap init "$APP_NAME" "$APP_ID" --web-dir www

node -e '
const fs=require("fs");
const c=JSON.parse(fs.readFileSync("capacitor.config.json","utf8"));
c.appName="دفتر المخزن";
c.appId="com.ahmedtarek.daftaralmakhzan";
c.server={url:"https://stock-cycle-keeper.lovable.app",androidScheme:"https",cleartext:false};
c.android={allowMixedContent:false,overrideUserAgent:"Mozilla/5.0 (Linux; Android 13; Pixel 6) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/121.0.0.0 Mobile Safari/537.36"};
fs.writeFileSync("capacitor.config.json",JSON.stringify(c,null,2));
'

npx cap add android

echo "== firebase push wiring =="
cp google-services.json android/app/google-services.json
cat > /tmp/patch-gradle.js <<'PATCHJS'
const fs = require("fs");
let root = fs.readFileSync("android/build.gradle", "utf8");
if (!root.includes("com.google.gms:google-services")) {
  root = root.replace(/dependencies\s*\{/, "dependencies {\n        classpath 'com.google.gms:google-services:4.4.2'");
  fs.writeFileSync("android/build.gradle", root);
  console.log("root build.gradle: google-services classpath added");
} else {
  console.log("root build.gradle: classpath already present");
}
let app = fs.readFileSync("android/app/build.gradle", "utf8");
if (!app.includes("com.google.gms.google-services")) {
  fs.writeFileSync("android/app/build.gradle", app + "\napply plugin: 'com.google.gms.google-services'\n");
  console.log("app build.gradle: plugin applied");
} else {
  console.log("app build.gradle: plugin already applied");
}
const mf = "android/app/src/main/AndroidManifest.xml";
let man = fs.readFileSync(mf, "utf8");
if (!man.includes("POST_NOTIFICATIONS")) {
  man = man.replace(
    '<uses-permission android:name="android.permission.INTERNET" />',
    '<uses-permission android:name="android.permission.INTERNET" />\n    <uses-permission android:name="android.permission.POST_NOTIFICATIONS" />'
  );
  fs.writeFileSync(mf, man);
  console.log("manifest: POST_NOTIFICATIONS added");
} else {
  console.log("manifest: POST_NOTIFICATIONS present");
}
PATCHJS
node /tmp/patch-gradle.js

echo "== release signing =="
if [ -n "${KEYSTORE_BASE64:-}" ]; then
  printf '%s' "$KEYSTORE_BASE64" | base64 -d > android/app/release.keystore
  cat >> android/app/build.gradle <<'SIGNGRADLE'

// توقيع نسخة الإصدار + رقم الإصدار (بيتضاف من سكربت البناء)
android {
    signingConfigs {
        release {
            storeFile file("release.keystore")
            storePassword System.getenv("KEYSTORE_PASSWORD")
            keyAlias "daftar"
            keyPassword System.getenv("KEYSTORE_PASSWORD")
        }
    }
    defaultConfig {
        versionCode 2
        versionName "1.1"
    }
    buildTypes {
        release {
            signingConfig signingConfigs.release
            minifyEnabled false
        }
    }
}
SIGNGRADLE
  echo "signing config appended"
else
  echo "KEYSTORE_BASE64 not set - building unsigned release"
fi

npx cap sync android

echo "== icon =="
curl -fsSL -o /tmp/icon.png "$SITE_URL/icon-512.png"
node -e '
const sharp=require("sharp"), fs=require("fs"), path=require("path");
const src="/tmp/icon.png";
const res="android/app/src/main/res";
const launcher={mdpi:48,hdpi:72,xhdpi:96,xxhdpi:144,xxxhdpi:192};
const fg={mdpi:108,hdpi:162,xhdpi:216,xxhdpi:324,xxxhdpi:432};
(async()=>{
  for(const dpi of Object.keys(launcher)){
    const sz=launcher[dpi];
    const dir=path.join(res,"mipmap-"+dpi);
    fs.mkdirSync(dir,{recursive:true});
    for(const n of ["ic_launcher.png","ic_launcher_round.png"]){
      await sharp(src).resize(sz,sz,{fit:"cover"}).png().toFile(path.join(dir,n));
    }
  }
  for(const dpi of Object.keys(fg)){
    const sz=fg[dpi];
    const dir=path.join(res,"mipmap-"+dpi);
    const inner=Math.round(sz*0.66);
    const buf=await sharp(src).resize(inner,inner,{fit:"cover"}).png().toBuffer();
    const pad=Math.round((sz-inner)/2);
    await sharp({create:{width:sz,height:sz,channels:4,background:{r:0,g:0,b:0,alpha:0}}})
      .composite([{input:buf,top:pad,left:pad}]).png()
      .toFile(path.join(dir,"ic_launcher_foreground.png"));
  }
  console.log("icons written");
})();
'
if [ -f android/app/src/main/res/values/ic_launcher_background.xml ]; then
  sed -i 's/#FFFFFF/#1F4D3A/gi' android/app/src/main/res/values/ic_launcher_background.xml
fi

echo "== build =="
cd android
chmod +x gradlew
./gradlew assembleRelease --no-daemon --stacktrace
cd ..

APK=android/app/build/outputs/apk/release/app-release.apk
ls -l "$APK"
SIZE=$(stat -c%s "$APK")

BADGING=""
BT=$(ls -d "${ANDROID_HOME:-/usr/local/lib/android/sdk}"/build-tools/* 2>/dev/null | sort -V | tail -1 || true)
if [ -n "${BT:-}" ] && [ -x "$BT/aapt2" ]; then
  echo "== badging =="
  BADGING=$("$BT/aapt2" dump badging "$APK" | head -8 || true)
  echo "$BADGING"
fi

echo "== release =="
if [ -z "${GH_TOKEN:-}" ] || [ -z "${GITHUB_REPOSITORY:-}" ]; then
  echo "GH_TOKEN or GITHUB_REPOSITORY not set - skipping release upload (the workflow still uploads the APK as an artifact)"
else
  TAG="v1.0-${GITHUB_RUN_NUMBER:-1}"
  NOTES=$(printf 'APK موقّع بمفتاح debug — يثبّت مباشرة على أندرويد.\n\nWebView حول الموقع الحي: %s\n\nالحجم: %s بايت\n\n%s' "$SITE_URL" "$SIZE" "$BADGING")
  jq -n --arg tag "$TAG" --arg name "دفتر المخزن $TAG" --arg body "$NOTES" \
    '{tag_name:$tag,name:$name,body:$body,draft:false,prerelease:false}' > /tmp/release.json
  RESP=$(curl -sS -X POST \
    -H "Authorization: Bearer ${GH_TOKEN}" \
    -H "Accept: application/vnd.github+json" \
    "https://api.github.com/repos/${GITHUB_REPOSITORY}/releases" \
    -d @/tmp/release.json || true)
  echo "$RESP" | head -c 400
  UPLOAD=$(echo "$RESP" | jq -r '.upload_url // empty' | sed 's/{.*$//')
  if [ -n "$UPLOAD" ]; then
    curl -sS -X POST \
      -H "Authorization: Bearer ${GH_TOKEN}" \
      -H "Content-Type: application/vnd.android.package-archive" \
      --data-binary @"$APK" \
      "${UPLOAD}?name=daftar-almakhzan.apk" | head -c 300
  else
    echo "release upload_url missing"
  fi
fi

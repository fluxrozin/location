# Location

個人所有のiPhoneで模擬位置の反映を調べるための試作です。v0.8.1はiOS 17.4以降の実機向けです。[実機手順](DEVICE.md)に従い、DVT経由で位置を設定・解除し、マップの現在地で確認します。**実機モードの駅ボタンはタップするとすぐに位置を送信します。他のアプリにも影響します。** UIだけを試す場合はモックを選んでください。

「接続 → 継続性テスト」からDVTの応答確認と設定中の自動ロック防止を利用できます。表示する経過時間は設定の送信時刻を基準にしています。位置の継続はマップで確認してください。

## v0.8.1 現在地オフセットの技術検証

「診断」でCore Locationの設定前・設定中・解除後の更新を比較します。位置情報の使用許可は手動開始時に求めます。自動同期は行いません。測定座標は端末のメモリ内で距離計算にのみ使い、外部送信・履歴保存はしません。測定終了、タブ切り替え、背景移行で結果を消去します。**測定を終了しても模擬位置は解除されません。画面上部で解除してください。** [実機試験の手順](DEVICE.md)を参照してください。

## ルート再生とGPX読み込み

「移動」で地図を長押しするか、GPXを読み込んでください。徒歩・自転車・自動車の速度または0.1〜300 km/hの任意の速度で経由地点を順に結びます。道路探索は行いません。再生には異なる地点が2点以上必要です。終点到達や一時停止だけでは位置は解除されません。[実機での確認手順](DEVICE.md)を参照してください。

「移動」では片道・往復・ループを選び、出発点と終点を入れ替えて逆方向に再生できます。往復は同じ経路を戻って終了し、ループは終点から出発点へ直線で戻って繰り返します。再生中は距離と到着予定を表示します。速度を変えたら「速度を適用」を押してください。

ルート名を入力して「保存」を押すと、地点・順序・方式・速度を端末に最大20件保存できます。保存名を押すと呼び出せます。保存先はファイル共有とバックアップの対象外の保護ファイルです。アプリを削除すると保存内容も消えます。

## 時間を指定して位置を維持する

iOS 26以降で「接続 → 位置維持」を開き、5分・30分・1時間・3時間から選びます。「位置設定と同時に開始」「時間終了時に自動解除」は初期状態でオフです。維持中は上部の「停止・解除」で終了できます。iOSによる中断や接続切れで自動解除できない場合があるため、必ずマップで復帰を確認してください。[実機試験の手順](DEVICE.md)も参照してください。

iOS 26以降では実機への位置設定後に「接続」タブの5分または30分の診断ボタンから[バックグラウンドでのDVT応答試験](DEVICE.md)を実行できます。診断中は座標を再送しません。終了後は「解除」を押し、マップで実位置に戻ったことを確認してから「実位置への復帰を確認した」を押すと確認までの時間を記録できます。

## 地図と保存地点

「接続」タブで実機・モックと接続方式を選択します。「地図」で長押し、住所・施設名検索、座標入力から地点を選び、設定ボタンで送信します。どのタブでも上部に状態と解除ボタンを表示します。

- 地図・検索には [MapKit](https://developer.apple.com/documentation/mapkit) と [Expoのネイティブビュー](https://docs.expo.dev/modules/native-view-tutorial/) を使います。地図表示と検索にはネットワークを使用し、検索語はAppleの検索サービスに送信されます。端末の現在地は取得しません。
- お気に入りは100件、実機に送信した地点は最新30件まで端末内に保存します。履歴記録は初期状態でオンです。「履歴」から停止と削除ができます。モックの設定は履歴に残りません。
- Expo Goでは地図・検索・永続保存は利用できません。座標入力とモックの確認ができます。

## WSLでの確認

Node 22.22.0、npm、Expo SDK 55を使用します。プロジェクト直下で実行します。

```sh
npm ci
npm run typecheck
npm run lint
npm test
npx expo install --check
npx expo export --platform ios
npm start
```

SDK 55対応のExpo GoでQRを開きます。WSLからiPhoneへLAN経由で到達できる必要があります。Expo Goの対応SDKが違う場合は下記Releaseを使います。[Expo Goと開発ビルド](https://docs.expo.dev/develop/)・[ローカルモジュール](https://docs.expo.dev/more/create-expo-module/)

1. 起動時は実機モードです。Expo GoではSwiftモジュールなし、独自ビルドでは「Swift応答あり・未接続」が期待値です。後者はJSからSwiftまでの疎通のみを示します。続いて[端末内の接続診断](DEVICE.md)を実施します。
2. 「接続 → モック」を選び、緯度 35.681236、経度 139.767125 を入力して「入力した座標を設定」。結果の座標を確認し、「解除」を2回押します。再度設定後に「切断」「接続」も確認します。モックはモードを離れると破棄されます。
3. 空欄や範囲外を拒否し、0や負数を受け付けることを確認します。アプリ復帰時は状態を再照会し、実機の外部VPNで設定中なら折り返しも確認します。座標は再送しません。

## 未署名IPA

[Location IPA](https://github.com/fluxrozin/location/actions/workflows/ios.yml) の Run workflow から main を選んで手動実行します。Appleの認証情報は不要です。成功後は実行結果の Artifacts から Location-unsigned を取得します。

公開リポジトリで[無料の標準ランナー](https://docs.github.com/en/billing/concepts/product-billing/github-actions)を使用します。macOSジョブは45分上限で、成果物は1日保持します。既定は macos-26 です。混雑時は macos-26-intel も選択できます。どちらも出力は実機arm64向けです。

[macos-26のイメージ](https://github.com/actions/runner-images/blob/main/images/macos/macos-26-Readme.md)上でXcode 26.4.1、CocoaPods 1.16.2を選択します。Macで再現する場合はRustのstableツールチェーン（rustup、cargo）、CMakeを用意し、 ios/ と build/ がない作業コピーで次を実行します。

```sh
export DEVELOPER_DIR=/Applications/Xcode_26.4.1.app/Contents/Developer
npm ci
gem install cocoapods -v 1.16.2 --no-document
bash scripts/ipa.sh
```

[スクリプト](scripts/ipa.sh)は[ideviceの実機用ビルド](scripts/idevice.sh) → Prebuild → pod install → Location.xcworkspaceとスキームの確認 → 実機Releaseビルド → 検査 → build/Location.ipa の順に進みます。既存の生成先がある場合は停止します。JS依存はpackage-lock.jsonで固定しています。Podfile.lockはCIで生成するため、Podの推移依存はビルドごとに変わる可能性があります。

## Windowsから実機へ

1. Actionsの Location-unsigned をダウンロードして外側のZIPだけ展開します。Windowsに[公式Sideloadly](https://sideloadly.io/)と同サイト指定のAppleドライバを導入します。所有者が許可した端末をUSB接続し、ロックを解除してPCを信頼します。
2. 端末と Location.ipa を選択し、無料Apple Accountでローカル署名して導入します。認証情報はローカルの署名画面だけで扱います。必要に応じて「設定 → 一般 → VPNとデバイス管理」で開発元を信頼し、「プライバシーとセキュリティ → デベロッパモード」を有効にして再起動・承認します。
3. PCを外し、Metroを止め、アプリを終了してホーム画面から再起動します。Swift応答とモックの設定・解除を再確認します。これがM0の合格条件です。
4. [Apple Personal Team](https://developer.apple.com/support/compare-memberships/)では通常7日間、端末ごとに3アプリまでです。期限前に同じアカウントと署名設定で更新します。[自動更新](https://sideloadly.io/faq)にはPC側の常駐機能とUSBまたはWi-Fi接続が必要です。署名前のIDは jp.rozin.location です。再署名後の実際のBundle ID、上書き可否、データ維持を記録します。現版の入力値はメモリ内のみで、再起動後の消失は仕様です。

[M1の調査・Windows比較・実機試験表](DEVICE.md)

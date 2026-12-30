# M1 接続とM2 固定位置の実機試験

個別の端末情報や試験結果は公開せず、末尾の表はローカルにコピーして記録してください。以下のOSSの報告は試験条件を決めるために使いました。DDIは同梱していません。

## v0.4.1 USB取込と開発者セッション

旧版と同じ署名設定で上書きし「保存済み」と表示されたら、取込を省略して手順4に進みます。Keychainの既存記録は自動で上書きしません。

「初期ハンドシェイク」はTCP接続後、既存のペアリング情報を検証する前の通信です。「ペアリング検証」は初期応答を受け取った後です。どちらも通信が途切れる可能性があります。コード1はソケットエラーです。v0.4.1では副コード1が受信途中の接続終了、2が接続リセット、3が切断後の送信、4が時間切れを示します。0は詳細不明です。これらの結果だけでは鍵の不一致を判定できません。

所有者の許可を得たiPhoneと、その端末で信頼済みのWindows PCだけを使用します。アプリにPCの既存のRemotePairing認証情報を持たせるため、導入元と署名を確認してください。PC側での初回登録は別作業です。転送処理は自動ペアリングしません。

1. [README](README.md)の手順で0.4.1を署名して導入します。USB接続は対象の1台だけにします。アプリの「実機 → USB取込を準備」を押し、画面を開いたままにします。
2. Windows PowerShellでこのリポジトリのルートを開き、以下を実行します。下記のWindows USB比較試験と同じpymobiledevice3 11.84.0の環境を使います。

```powershell
$python = "$env:LOCALAPPDATA\LocationTest\Scripts\python.exe"
& $python -B .\scripts\transfer.py
```

3. iPhoneに表示された12桁の英数字をPCに入力します。転送完了を確認し、iPhoneで「転送後に取込」を押します。照合不一致や途中中断時は「中止」から準備し直します。コードやファイルを共有する必要はありません。
4. 「保存済み」になったらUSBを抜き、Wi-Fi接続中に「認証してDVTに接続」を押します。初期設定の「直接」ではVPNをオフにし、この端末のIPv4、次にIPv6を試します。外部VPNの手順は下記を参照してください。TCP、ペアリング認証、トンネルとRSD、DVTを区別して表示します。DVTで失敗する場合はデベロッパモードと下記のDDI準備状況を確認してください。
5. 未設定時は「切断」またはバックグラウンド移行でハンドルを解放します。「状態を再表示」は保存済み状態の照会です。回線の生存確認には再接続を使います。位置設定中は先に解除します。
6. 取り消すときは「切断 → ペアリング情報を削除」。アプリ再起動後に再び準備ボタンが表示されることを確認します。PCのペアリング記録とiPhone側の信頼は残ります。削除はアンインストールや署名変更の前に実行してください。

### 外部ループバックVPNでの比較

1. 信頼できるWi-Fiで通常のVPNを停止します。[StikDebug](https://github.com/StikDebug/StikDebug) が案内する [Clash Mi](https://apps.apple.com/jp/app/clash-mi/id6744321968) に、次のURLから設定を追加し、選択して開始します。設定は外部提供です。内容を確認してから利用してください。通常の通信は直接送信され、元のVPNの保護はありません。

```text
https://raw.githubusercontent.com/StikDebug/StikDebug/a70698fb4d720c8dfcbe98b444e28ebfb8fe2b36/loopback.yaml
```

2. Locationで「実機 → 外部VPN → Bonjour・TCP診断」を押します。「VPN端末内折り返し成功」「IPv4 TCP 成功」を確認したら「認証してDVTに接続」を押します。ペアリングは直接接続と共通です。方式別の直近の診断または接続結果はメモリ上に保持します。切断後も前回の結果は残ります。
3. 位置の解除と復帰を確認後はLocationを切断し、Clash Miを停止して元のVPN設定に戻します。

外部VPN方式は10.7.0.1固定です。診断時と認証時にそれぞれ、VPN経路とアプリの一時TCPポートへのランダム値の折り返しを確認します。確認できなければ開発者サービスへの通信を中止します。接続先ポートはBonjourで取得し、認証とトンネルのソケットは確認したVPNインターフェースに固定します。自動で別方式には切り替えません。折り返し確認はVPN提供元の信頼性を保証しません。

### 固定位置の設定と解除

1. ナビなど現在地を利用する作業を終え、マップの現在地表示を確認します。上の手順で接続方式を選びます。未接続時は設定・解除の操作時に接続します。
2. 「実機」で「東京駅」（35.681236, 139.767125）を押します。タップで即座に送信します。「設定送信済み」の表示後、マップの現在地ボタンを押し、青い点が東京駅付近にあるか確認します。
3. Locationに戻り「大阪駅」（34.702485, 135.495951）を押し、同様に確認します。任意の座標は緯度と経度を入力して「設定」を押します。
4. Locationで「解除」を押し、送信後にマップの青い点が実位置へ戻ったか確認します。送信成功だけでは反映や復帰を判定できません。アプリには実位置を取得する機能はありません。

設定中はマップへの切り替えで意図的に切断しません。iOSの停止や通信断で設定が継続しない可能性があります。復帰時に自動で座標を再送しません。解除の未完了を示す接続方式だけを端末の設定に記録し、解除の応答後に削除します。座標履歴は保存しません。

### 放置後の解除と再接続

- 外部VPNで設定中は、画面に戻ったときと解除前に端末内の折り返しとVPNインターフェースを確認します。折り返しの成功だけではDVT接続や模擬位置の継続を判定できません。
- 「状態不明」でも「Bonjour・TCP診断」を実行できます。診断では解除も位置設定も行いません。Wi-Fiを確認し、VPN経路や折り返しに失敗した場合はClash Miを停止してループバック設定で再接続し、再診断してください。
- 「解除」または「再接続して解除」を押し、ボタン下の処理段階と経過秒数を確認します。既存の経路が変わった場合や既存接続で解除が失敗した場合は、一度だけ接続を作り直して解除を試みます。状態不明からは新しい接続で一度試します。設定の自動再送はしません。
- 位置サービスの応答待ちは各15秒です。経過120秒の表示は遅延の警告です。未完了の処理に重ねて新しい操作は開始しません。応答がない場合はアプリを開き直して解除状態とマップの現在地を確認してください。

失敗する場合は下記Windows USB比較試験の解除コマンドを使い、マップの現在地を確認してください。解除できるまでペアリング情報を削除しないでください。

### 転送時の注意

転送はUSBファイル共有経由です。一時公開鍵のSHA-256先頭12桁を照合し、PCからは対応端末の署名鍵とホスト識別子をRSA-OAEP/SHA-256で包んで送ります。転送用の秘密鍵はメモリ内だけに保持し、アプリ側の記録は端末ロック解除中のみ読めるKeychainに保存します。強制終了で共有領域に公開鍵と暗号文が残ったときは再度準備して中止してください。ファイル共有にほかの個人ファイルは置かないでください。実データを使わない転送テストは `python -B -m unittest discover -s tests -p transfer_test.py` です。

## 端末内の接続診断

1. Release版を署名して導入し、PCから切り離します。デベロッパモードは有効のまま、信頼できるWi-Fiに接続し、VPNをオフにします。
2. 「実機」で「Bonjour・TCP診断」を押します。ローカルネットワークの許可を求められたら許可します。初回が時間切れなら許可後に再試行します。許可画面が出ない場合も結果を記録します。
3. Bonjourの検出、ポート解決、IPv4・IPv6のTCP結果を記録します。失敗した段階より後の処理は未判定です。診断後は必要に応じてVPNを元に戻します。
4. 必要に応じてVPNのオン・オフだけを変えて再診断します。「状態を再表示」は通信を再試行しません。

[公開例](https://github.com/StikDebug/StikDebug/pull/480)のサービス種別を使い、[LocalCheck.swift](modules/location-session/ios/LocalCheck.swift) が [DNS-SDのLocalOnly](https://github.com/apple-oss-distributions/mDNSResponder/blob/main/mDNSShared/dns_sd.h) と lo0 を個別に調べます。片方以上で解決できたポートにだけ接続します。両者が異なるポートを返した場合は接続しません。直接接続の宛先は 127.0.0.1 と ::1 です。各ソケットは結果取得後に閉じます。サービス名、アドレス、端末IDを結果として保存・送信しません。診断単体は認証を行わないため、TCP成功時も認証セッションは未接続です。検出失敗だけでVPN必須とは判定できません。

## 通信の切り分け

- [StikDebug](https://github.com/StikDebug/StikDebug) とその派生の [TLocation](https://github.com/truongkma/t-location) はiOS 17.4以降を対象とし、TLocationではペアリング、外部ループバックVPN、開始時のWi-Fi接続が前提です。両者はAGPL系です。TLocationの同梱静的ライブラリの正確な版は未確定です。[LocSim](https://github.com/Rockykln/locsim) も17.4以降を想定し、DDI未マウント時の準備とidevice v0.1.68の取得方法を記載しています。初回の比較対象を17.4以降とします。OSごとの採否は実測で決めます。
- [LocalDevVPN #31](https://github.com/jkcoxson/LocalDevVPN/issues/31) のWi-Fiオフ・VPN接続中の追試では127.0.0.1へのTCP接続に成功しています。[Pinky](https://github.com/DIYgod/pinky/blob/main/docs/notes/standalone-phone.md) はIPv6の ::1 で拒否を記録し、トンネル経由で開発者サービスを利用しています。いずれもVPN無効で位置設定から解除まで成功した根拠にはなりません。
- まずVPN無効で公開されたサービスの発見情報を使いIPv4とIPv6を別々に確認します。ポートは固定しません。失敗段階を記録し、同一条件で外部ループバックVPNに切り替えます。通常のインターネット向けVPNは比較対象外です。[Appleの機能表](https://developer.apple.com/help/account/reference/supported-capabilities-ios/)に照らし、Personal TeamでNetwork Extensionsの署名を前提にできないため内蔵VPNは除外します。Bonjourのサービス宣言とローカルネットワーク利用目的をapp.jsonに記載しています。無料再署名後の権限と通信可否は未確認です。
- [バックグラウンド実行](https://developer.apple.com/documentation/xcode/configuring-background-execution-modes)による常時接続は想定しません。復帰時はSwiftセッションの保持状態を照会します。現段階ではOSやマップへの反映は取得できません。

## ideviceの検査

[公式v0.1.68](https://github.com/jkcoxson/idevice/releases/tag/v0.1.68) の idevice-xcframework-v0.1.68.zip を作業先外で検査しました。SHA-256 は `c9eccdd1942de756d746a2569d93302774ab0eff1cff314ec8118f768b3d8dc7` で、リリースAPIとLocSim指定値に一致しました。[前版からの変更](https://github.com/jkcoxson/idevice/compare/v0.1.67...v0.1.68)にはRPPairingのOPACK参照のデコード修正があります。

v0.4.1は配布済みバイナリの代わりに[同版のソース](https://github.com/jkcoxson/idevice/tree/v0.1.68)をチェックサム検証し、[変更差分](third_party/verify-only.patch)を適用して実機用XCFrameworkを生成します。標準の再ペアリング処理を呼ばず、認証済みトンネルでRSDとDVTの応答を確認します。タイムアウトはトンネル試行各15秒、DVT接続、位置チャンネルの作成、設定、解除が各15秒です。[ライセンス一覧](third_party/IDevice-Licenses.txt)をIPAに含めます。

秘密鍵、ペアリング資料、Apple認証情報、端末ID、実位置や移動履歴をプロジェクト、ログ、CI、チャットに残さないでください。

## Windows USB比較試験

所有者の同意を得た1台だけを接続し、Appleドライバ、PCの信頼、デベロッパモードを確認します。位置依存のアプリに影響するためナビ等の利用中は避けます。以下は [pymobiledevice3 v11.84.0](https://github.com/doronz88/pymobiledevice3/tree/v11.84.0) の[コマンド定義](https://github.com/doronz88/pymobiledevice3/blob/v11.84.0/pymobiledevice3/cli/developer/dvt/simulate_location.py)に基づく未実行のPowerShell手順です。iOS 17.4以降を想定しています。

```powershell
py -3.12 -m venv "$env:LOCALAPPDATA\LocationTest"
$python = "$env:LOCALAPPDATA\LocationTest\Scripts\python.exe"
& $python -m pip install pymobiledevice3==11.84.0
& $python -m pymobiledevice3 developer dvt simulate-location --help
& $python -m pymobiledevice3 mounter auto-mount
& $python -m pymobiledevice3 developer dvt simulate-location set -- 35.681236 139.767125
```

DDI準備にはダウンロードと端末へのマウントを伴う場合があります。失敗時は設定に進まず[トラブルシュート](https://github.com/doronz88/pymobiledevice3/blob/v11.84.0/docs/guides/troubleshooting.md)で対応OS・トンネル・DDIを確認します。設定中はコマンドを維持し「マップ」で現在地ボタンを押して青い点を確認します。Ctrl+C後、明示的に解除し青い点の復帰を確認します。

```powershell
& $python -m pymobiledevice3 developer dvt simulate-location clear
```

復帰不明なら同じ接続で解除を再試行し、必要なら端末を再起動して屋外等で再測位します。復帰を確認するまで判定は「状態不明」です。

## 試験表

位置情報サービスとマップの現在地許可を確認します。場所は試験地点名と一致・不一致だけを記録します。PC、Wi-Fi、インターネット、VPNは独立に記入します。

| 機種・iOS | ビルド・署名 | PC・Wi-Fi・VPNの状態 | 操作 | 期待結果 | 実測結果・経過時間 | 判定・未解決点 |
|---|---|---|---|---|---|---|
| 未確認 | Release・無料署名予定 | PCなし・Wi-Fi/ネット/VPN未確認 | 終了→再起動→再確認 | Metroなしで起動、Swift応答 | 未実施 | M0未検証 |
| 未確認 | 同一署名で更新予定 | PCあり・他未確認 | 再署名→起動 | ID、期限、上書き確認 | 未実施 | 永続データなし |
| 未確認 | Windows比較 | USB・Wi-Fi/ネット/VPN未確認 | 東京駅→マップ→解除 | 青い点移動と復帰 | 未実施 | 単体判定から除外 |
| 未確認 | 未確認 | PCなし・Wi-Fiあり・ネット未確認・VPNなし | localhost両系統で各段階を確認 | 認証、DVT、設定、反映、解除、復帰 | 未実施 | 失敗段階を記入 |
| 未確認 | 未確認 | PCなし・Wi-Fiあり・ネット未確認・外部VPNあり | 同条件で再試験 | 同上 | 未実施 | VPN名と版を記入 |
| 未確認 | 未確認 | PCなし・Wi-Fiなし・モバイル通信・VPN状態記入 | 切断→再接続→解除 | 不明表示と復旧確認 | 未実施 | 接続開始時と切替後を分離 |

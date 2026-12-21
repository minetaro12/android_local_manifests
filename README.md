# android_local_manifests
Local manifests for building LineageOS 18.1 for the Sharp Android One S3 (rome_sprout)

## SSH ビルド手順

**GCPの作成・起動は毎回、費用見積もりの提示と明示承認を先に行う。**
これらのスクリプトはVMを起動・停止しない。ローカルでのAndroidビルドは行わない。
Ubuntu 22.04 x86_64、専用の作業ディスクを /mnt/build にマウント済みのSSHホストを想定する。
初回のソース同期とbootimageビルドは成功。setup-host.sh は sudo と Ubuntu universe のパッケージを使用する。

### ローカルからの転送

各リポジトリが同じ親ディレクトリにあり、device の extract-files.sh を実行済みとする。
BUILD_HOST には承認済みの接続先を指すSSH設定の別名を指定する。

```bash
export BUILD_HOST=s3-sh-builder
cd android_local_manifests
./scripts/push-device.sh
ssh -t "$BUILD_HOST" 'bash ~/s3-sh/scripts/setup-host.sh && tmux new-session -A -s rome'
```

push-device.sh は端末ツリーを専用の ~/s3-sh/device にミラーする。このディレクトリは転送のたびにローカルと同期されるので直接編集しない。
純正全ダンプ、実機ログ、Git認証情報は転送しない。

### SSH先のtmux内

```bash
~/s3-sh/scripts/sync-source.sh
~/s3-sh/scripts/build-recovery.sh
```

同期成功を確認してからビルドする。SYNC_JOBS は既定6、JOBS は既定でホストのCPU数。
Spotで停止した場合、再承認後に同じディスクをマウントし、失敗した工程から再開する。
SSHのみ切断された場合は `tmux attach -t rome` で戻る。
ソース更新が不要な反復では push-device.sh と build-recovery.sh だけを再実行する。

純正boot本体の再現検査に続いて m bootimage を実行する。
/mnt/build/artifacts/ 以下にUTCのビルドIDごとに boot.img、固定リビジョンmanifest、端末入力一覧、チェックサムを保存する。
ログは /mnt/build/logs/ に残る。失敗したビルドの出力は使用しない。

### ローカルで回収

```bash
./scripts/fetch-artifacts.sh logs
./scripts/fetch-artifacts.sh YYYYMMDD-HHMMSS
```

第2コマンドには成功時に Verified と表示されたIDを指定する。
保存先は roms/s3-sh/chatgpt/generated/builds/。回収後は速やかにVMを停止し状態確認する。
失敗時もログを回収し、VMを停止する。Persistent Disk の削除には別途承認が必要。

### manifest の扱い

rome_sprout.xml は両リポジトリを公開先から取得できる場合の .repo/local_manifests/ 用。
初回は未公開のローカル変更を使うためXMLをインストールせず、上流のみ repo sync し、端末ツリーを rsync で配置する。
この2方式は併用しない。スクリプトは既存のGit checkoutへの上書きを拒否する。
Phase 1では proprietary_vendor_sharp_rome_sprout の中身には依存しない。

### GCPの事前確認

通常のWSLから `./scripts/check-gcp.py` を実行する。現在選択中のプロジェクトで
Compute Engine APIの有効状態、候補3リージョンの割り当て残量、ゾーン別マシンタイプを照会し、
兄弟リポジトリ roms の s3-sh/chatgpt/generated/gcp-check.json に保存する。
APIの有効化、リソース作成、起動は行わない。掲載されたゾーンのSpot在庫は保証されない。
取得に失敗した場合、以前の出力は更新されない。料金とプロジェクトを再確認し、必ず起動承認を別途取得する。

### 承認済みの初回作成

通常のWSLで `./scripts/create-builder.sh` を一度だけ実行する。us-west4-a に s3-sh-builder を新規作成し、
起動から6時間で STOP を設定する。既存VMの起動は行わない。デフォルトVPCを使用し、ファイアウォールは変更しない。
VMの起動スクリプトは新規の空の450 GiBディスク s3-sh-work のみを初期化し /mnt/build にマウントする。
出力されたSSHコマンドで接続後に `findmnt /mnt/build` で確認する。作成後の確認で失敗した場合は再実行せず、
VMとディスクの状態を照会する。停止後もディスク料金がかかる。再起動・削除は別途承認を得る。

### 作成済みGCPホストでの一括実行

通常のWSLで `./scripts/run-gcp.sh` を実行する。既存の builder-created.json に記録したVMだけを使い、
起動や再作成は行わない。gcloud compute ssh/scp で認証し、VMのID、稼働状態、Spot、停止期限、
ディスク容量とマウント元を確認する。SSH用の初回鍵生成・登録はgcloudが行う。
依存関係導入、repo同期、Recoveryビルド、成果物回収、手元の検査までターミナルを開いたままにする。
この経路では別途 push-device.sh や tmux の起動は不要。

出力先は roms/s3-sh/chatgpt/generated/builds/<UTCセッションID>/。
session.log に進捗とエラーを記録する。成功時は同じディレクトリの <ビルドID>/boot.img を検査してVMを停止する。
失敗時は停止コマンドに進まない。6時間の停止期限までは課金が続き得るため、修正作業を中断する場合は
`gcloud compute instances stop s3-sh-builder --project=gen-lang-client-0781928415 --zone=us-west4-a` を実行する。

### 同期完了後の再試行

VMが稼働中で、対象ディスクで repo sync が成功済みなら、通常のWSLで
`./scripts/run-gcp.sh --resume` を使う。端末ファイルとスクリプトは再転送し、
パッケージ導入と同期は省略する。停止済みVMを起動する処理は含まない。
純正boot再現テストでは、未署名v0出力のsecond_addrとIDをS2021形式に合わせてから
元のペイロードのSHA-256と比較する。Recoveryも配布用コピーにだけ同じ処理を行う。

### 生成済みイメージのみ回収

ビルド成功後に検査で停止した場合は、稼働中の同じVMに対して
`./scripts/run-gcp.sh --collect YYYYMMDD-HHMMSS` を実行する。
引数には session.log 内の Build ID を指定する。再同期・再ビルドは行わず、リモートと手元の
SHA-256を比較し、手元でboot.imgの内容を検証する。合格後にVMを停止する。

### 初回Recoveryの一時起動経路の切り分け

再起動の明示承認を得た既存のビルドVMが稼働中の場合に限り、
`./scripts/run-gcp.sh --ramdisk-test` でビルド 20261221-044809 の検証済みコピーから比較用イメージを作る。
ホスト上の /mnt/build/artifacts とローカルの初回回収物が必要。同期・コンパイルはしない。
Magiskイメージは転送も組み込みもしない。展開後のカーネル引数名以外の変更がないことと、
DTB・ramdiskの一致を両側で検査し、回収後にVMを停止する。生成物は fastboot boot 専用で、書き込み禁止。

### Phase 2 の systemimage

start-system-builder.py の S3-SH source ready は起動確認の終了。起動済みの
e2-standard-16 Spot で以下を実行する。新規起動、repo sync、実機への書き込みは行わない。

```bash
./scripts/run-gcp.sh --system
```

専用 OUT_DIR でビルドして system.img と検査用ファイルを回収する。転送のハッシュ検査成功時、
またはリモートビルド失敗を明示的に受信した場合に既存VMを停止する。
SSH切断や転送失敗時は停止を確認する。ログは generated/builds 配下の session.log と remote.log。

# S3-SH 単体カーネルビルド

S2014 公開ソースを S2019 実機の設定と比較する検証用。S3_S2014.tar.gz は
ワークスペース直下。既存の e2-standard-16 Spot と /mnt/build/lineage の GCC 4.9 を使う。
プロジェクト gen-lang-client-0781928415、ゾーン us-west4-a、VM s3-sh-builder。
直近の停止セッション 20261221-121858 を再試行の基準にする。

## 実行

ワークスペース直下から、ローカル事前検査のみなら次を実行する。

```bash
./android_local_manifests/scripts/run-kernel.sh --check 20261221-121858
```

費用と起動の明示承認後に限り、次の1コマンドで起動から停止まで実行する。
取得時のTLSエラーがあり、固定SHA-256は手動取得ファイルとの一致のみを確認する。
信頼できる経路で取得したことを確認してから実行する。

```bash
./android_local_manifests/scripts/run-kernel.sh --start 20261221-121858
```

start-system-builder.py の一回限りの起動処理を再利用する。別途起動コマンドを実行しない。
再試行は事前承認後、今回の停止済みセッションIDを引数にする。
SSH 準備失敗などで instance.json がなければ、起動状態とログを先に確認する。
通常終了・ビルド失敗時に停止処理を試みる。手元PCの電源断や通信断では停止確認が必要。
VM の最長稼働時間は6時間。緊急停止は以下を使用する。

```bash
gcloud compute instances stop s3-sh-builder --project=gen-lang-client-0781928415 --zone=us-west4-a --quiet
```

## 実行内容と制約

- 転送は純正連結DTB、ソース、抽出済み S2019 kernel.config、ビルドと検査のスクリプト。
  repo sync、OS全体のビルド、端末操作は行わない。
- SSH 先の sudo と systemd-run を使用。ビルド自体は一般ユーザー権限で実行し、
  ネットワークとホームを分離。新しい /mnt/build/kernel-<UTC ID> を作業先にする。
  空き容量12 GiB以上を要求。ビルド用ユニットは90分で打ち切る。
- arch/arm64/configs/qe44_defconfig から .config を生成し、S2019との差を記録。
  ソースのファイルは変更しない。GCC 4.9 を CC に直接指定し、旧 Python ラッパーによる
  警告検査は実行しない。ホストの旧 dtc のため HOSTCC に gcc -fcommon を指定。
  Image.gz と modules を16並列で作成し、作業領域内に modules_install する。
  モジュール署名の鍵はカーネルビルドで生成され、秘密鍵を回収対象に含めない。
  作業ディレクトリはVM停止後も保持される。
- roms/s3-sh/chatgpt/generated/builds/<UTC ID>/ にログを保存。成功時は
  Image.gz-dtb、kernel.config、config.diff、Module.symvers、kernel.release、
  signing_key.x509、modules.tar.gz、check.log、SHA256SUMS を回収。
  final-status.txt の TERMINATED を確認する。失敗時には session.log と remote.log を確認する。
- ARM64、リリース、DTBの構造とQE44、モジュールのvermagicと署名末尾、タッチ用モジュールを検査。
  署名の真正性・実機とのABI互換性・動作を保証しない。boot.img の生成と実機試験は別工程。

ローカルではアーカイブの展開、純正ファイルによる検査器の試験、起動・回収・失敗停止の模擬試験まで。
実GCPでの権限、ツールチェーン実体、公開ソースのコンパイル可否は未確認。

S2014 の sharp-shdisp-rome.dtsi が参照する DB パネル定義はアーカイブにない。
Image.gz に S2019 と S2021 で一致する純正 DTB 102個を元の順序で連結する。
入力は android_device_sharp_rome_sprout/prebuilt/kernel.gz-dtb から切り出し、
転送前、転送後、成果物の再検査時に DTB 全体の SHA-256 を照合する。
この構成では公開ソースからの DTB 生成と新しいカーネルとの動作互換性は未確認。

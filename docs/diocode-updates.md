# DioCode 的应用内更新

更新的流程、清单格式和各系统怎么安装，见 [auto-update.md](auto-update.md)。那份文档讲的是 BaoCode，DioCode 只有下面几点不同：

| | DioCode |
| --- | --- |
| 清单 | 每个 GitHub Release 的附件 `latest.json`，应用读 `https://github.com/wangbingnan136/diocode/releases/latest/download/latest.json` |
| 安装包 | 同一个 Release 的附件 |
| 签名私钥 | 发版电脑的 `~/.diocode-release/update-signing.key`，不进仓库 |
| 公钥 | `lib/update/update_signature.dart` 的 `updatePublicKey` |
| 本地试更新 | 环境变量 `DIOCODE_UPDATE_URL` 指向另一份清单 |

## 每次发版

安装包都下载到一个文件夹后，签名并生成清单，再和安装包一起附到 Release：

```sh
V=0.8.0; cd <安装包的文件夹>
BAOCODE_UPDATE_SIGNING_KEY=~/.diocode-release/update-signing.key \
  dart run <仓库>/tool/release_manifest.dart \
  --macos-arm64 $PWD/DioCode-$V-mac-arm64.zip --macos-x64 $PWD/DioCode-$V-mac-x64.zip \
  --windows $PWD/DioCode-$V-setup.exe --windows-arm64 $PWD/DioCode-$V-setup-arm64.exe \
  --linux-x64 $PWD/DioCode-$V-linux-amd64.deb --linux-arm64 $PWD/DioCode-$V-linux-arm64.deb \
  --notes-zh <仓库>/release-notes/diocode/$V.zh.md --notes-en <仓库>/release-notes/diocode/$V.en.md \
  --manifest $PWD/latest.json
```

- **漏了 `latest.json`**：应用检查更新会报错，因为它总是去最新的 Release 找这个文件。
- **签名之后又换了安装包**：要重新签，否则应用校验不过，会拒绝安装。
- **私钥要备份**：丢了以后，已安装的 DioCode 就收不到更新，只能让用户手动重装。私钥也不能给别人，有它就能让所有 DioCode 装上别人的程序。

0.7.0 和更早的版本没有应用内更新，要手动装一次 0.8.0。

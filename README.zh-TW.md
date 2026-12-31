<p align="center">
  <img src="docs/images/icon.png" width="96" height="96" alt="Trident 的 App 圖示">
</p>

<h1 align="center">Trident for iOS</h1>

<p align="center">
  <b>對的 build，裝到對的 iPhone。一個快捷鍵。</b><br>
  一款 Mac App，把 Xcode 建好的 App 透過 USB 或 Wi‑Fi 裝到 iPhone、iPad 實機。
</p>

<p align="center"><a href="README.md">English</a> · 繁體中文</p>

<p align="center">
  <a href="https://github.com/g761007/trident-ios/releases/latest"><img src="https://img.shields.io/github/v/release/g761007/trident-ios" alt="最新版本"></a>
  <img src="https://img.shields.io/badge/macOS-26%2B-blue" alt="macOS 26 以上">
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-yellow" alt="MIT 授權"></a>
  <img src="https://img.shields.io/badge/Developer%20ID-notarized-brightgreen" alt="Developer ID 簽章並經公證">
</p>

<p align="center"><i>原名 AppDeployX。</i></p>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/AF01-zh-Hant-dark.png">
  <img src="docs/images/AF01-zh-Hant-light.png" alt="Trident 選了 App Lumen 的 build 318，準備裝到測試機 A 和測試機 B">
</picture>

<p align="center"><sub>示意資料：截圖裡的 App 和手機都是虛構的。</sub></p>

```bash
brew install --cask g761007/tap/trident-ios
```

**[下載 Mac 版](https://github.com/g761007/trident-ios/releases/latest)** · 免費 · MIT · 已簽章並經公證

- **永遠知道裝到哪裡。** 按「安裝」之前，底部那一列就寫明是哪個 build、要裝到哪幾支手機。
- **要裝幾支都可以。** 最多 3 支同時裝，其他的依序排隊；一支失敗不會擋住其他支。
- **裝之前先檢查。** iOS 版本太舊、描述檔沒包含這支手機、描述檔過期、只支援 iPhone 的 App 裝到 iPad。
- **結果說得清楚。** 每支手機都寫出發生什麼事、原因和下一步。Xcode 已經建好新版時，重試會先提醒你。

> 說明：docs/ 裡的詳細文件目前只有英文版。

## 為什麼用 Trident

要把剛建好的版本裝到幾支測試機，通常得在 Xcode 裡切換目標裝置、每支手機各跑一次，裝完還不確定每支手機上現在是哪個 build。

Trident 把這件事集中在一個地方。Trident 開著時，你在 Xcode 建置的每個 App（實機或模擬器 build）都會出現在側欄，有固定的快捷鍵（⌘1–⌘9）。每個 App 記得上次裝到哪幾支手機，所以下次安裝只要一個快捷鍵（⌘R）。底部那一列永遠像一句話：這個 build，裝到這幾支手機。

有問題時，Trident 會在安裝之前就告訴你，不是等安裝失敗才知道。如果你確定沒問題，「仍要安裝」只對這支手機、這個 App、這個 build 有效。你沒按「安裝」，就什麼都不會裝。

Trident 使用 Apple 的 `xcrun devicectl`（隨 Xcode 安裝）；iOS 16 以前的手機可以選用 `ios-deploy` 作為後備。

## 使用流程

1. **在 Xcode 建置**（Trident 開著時）。Trident 會抓到新的 build（實機或模擬器），並標上「剛建置」。
2. **在側欄選 App**（⌘1–⌘9）。上次裝過的手機會再勾起來。
3. **安裝**（⌘R）。每支手機各自顯示結果，失敗的可以重試。

## 功能

- **哪個 build 裝到哪裡：** 底部那一列寫出 build 和手機；結果留在該 App 的頁面。[說明（英文）](docs/usage.md#what-trident-does-for-you)
- **多支同時裝：** 勾幾支都可以，最多 3 支同時裝，其他的排隊（[可調整，英文](docs/advanced-settings.md#installs-at-the-same-time)）；`ios-deploy` 手機、Wi‑Fi 手機和模擬器一次一支。[說明（英文）](docs/usage.md#what-trident-does-for-you)
- **裝之前先檢查：** 最低 iOS 版本、iPhone 或 iPad、描述檔包含的手機與到期日；「仍要安裝」只對這支手機 × 這個 App × 這個 build 有效。[說明（英文）](docs/usage.md#what-trident-does-for-you)
- **結果清楚：** 每支手機一列，寫出失敗原因和下一步。[疑難排解（英文）](docs/troubleshooting.md)
- **重試會用新的 build：** Xcode 又建了新版時，重試按鈕會先寫出新的 build 編號，例如「重試 → (319)」。[說明（英文）](docs/usage.md#how-to-use)
- **自動找 build：** DerivedData 裡最新的實機和模擬器 build、Xcode 的 Archives 裡最新的 archive，加上你自己加入的資料夾。[說明（英文）](docs/usage.md#where-trident-finds-builds)
- **也收 `.ipa`：** 拖進視窗或用 ⌘O 選，例如 fastlane 匯出的那一個。[說明（英文）](docs/usage.md#installing-an-ipa)
- **USB 與 Wi‑Fi：** Wi‑Fi 安裝比較慢，超過 10 分鐘會停止。[說明（英文）](docs/usage.md#wi-fi-devices)
- **iOS 模擬器：** 已經開著的模擬器會列在手機後面，裝的是同一個 App 的模擬器 build。[說明](#ios-模擬器)
- **鍵盤操作：** ⌘1–⌘9、⌘R、⌥⌘R 等。[快捷鍵（英文）](docs/usage.md#keyboard-shortcuts)
- **介面有英文與繁體中文**，並支援 VoiceOver。

## iOS 模擬器

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/SIM01-zh-Hant-dark.png">
  <img src="docs/images/SIM01-zh-Hant-light.png" alt="Trident 選了 Orbit Notes 的模擬器 build：勾了兩個 iOS 模擬器，三支測試機顯示為灰色，並有「改用實機 build」連結">
</picture>

<p align="center"><sub>示意資料：截圖裡的 App、手機和模擬器都是虛構的。</sub></p>

- **只用已經開著的模擬器。** 已經開著（booted）的模擬器會列在手機後面，標成「模擬器」。Trident 不會開啟、關閉或清除模擬器：請在 Xcode 或 Simulator App 裡開啟，切回 Trident 時就會出現。
- **模擬器要用模擬器 build。** 在 Xcode 把執行目標選成模擬器再建置。Trident 會在 DerivedData 找到這些 build，和實機 build 列在一起。
- **一次安裝只用一種 build。** 選了模擬器 build 時會略過手機，選了實機 build 時會略過模擬器。這些列會變成灰色（裝置本身沒有問題），並提供「改用實機 build」或「改用模擬器 build」，點一下就換好 build。
- **一眼看出 App 有哪些 build。** 側欄 ⌘ 編號下方和 build 選單裡的小圖示，標出有沒有實機 build（手機圖示）、模擬器 build（Mac 加手機圖示），或兩種都有。
- **自己排一條隊。** 模擬器一次裝一台，可以和手機同時進行，一樣算在「最多 3 支同時裝」裡。

更多說明（英文）：[Using Trident 的 iOS Simulators](docs/usage.md#ios-simulators)。

## 系統需求

| 項目 | 需求 |
|------|------|
| macOS | 26.0 以上（Apple Silicon 或 Intel） |
| Xcode | 必要：提供 `xcrun devicectl`，也負責建置要安裝的 `.app` |
| ios-deploy | 選用：只用於 devicectl 不能安裝的手機（iOS 16 以前），只支援 USB。[設定方式（英文）](docs/advanced-settings.md#ios-deploy-ios-16-and-earlier) |
| 手機 | iPhone／iPad 實機，透過 USB 或 Wi‑Fi 連接，已和這台 Mac 配對（點過「信任」），並開啟開發者模式；或已經開著的 iOS 模擬器 |
| App | 實機用的 build（`.app`、Xcode 的 archive 或 `.ipa`），用包含這支手機的描述檔簽章（Development、Ad Hoc 或 Enterprise，不能是 App Store 或 TestFlight）；模擬器要用模擬器 build |

Trident 是 Developer ID App，不在 Mac App Store 上架。它要執行 `xcrun devicectl` 和 `ios-deploy`、讀取磁碟上任何位置的 `.app` 和 `.ipa`、監看 DerivedData 和 Archives，所以沒有使用 App Sandbox。

## 安裝與更新

- **Homebrew**（來自開發者自己的 tap，不是 Homebrew 官方套件庫）：

  ```bash
  brew install --cask g761007/tap/trident-ios
  ```

  寫出完整的 cask 名稱，代表 Homebrew 只信任這個 tap 裡的這一個 cask。移除用 `brew uninstall --cask trident-ios`（加 `--zap` 會一併刪除設定，包括這台 Mac 上 AppDeployX 1.2 的設定）。
- **下載：** 從 [GitHub Releases](https://github.com/g761007/trident-ios/releases/latest) 下載 `Trident-<版本>.zip` 和 `Trident-<版本>.zip.sha256`。可以用 `shasum -a 256 -c Trident-<版本>.zip.sha256` 驗證（會顯示 `OK`），解壓縮後把 `Trident.app` 移到「應用程式」。App 已用 Developer ID 簽章並經 Apple 公證，是通用版本（Apple Silicon 和 Intel）。
- **更新**（1.3 起）：選單 **Trident ▸ 檢查更新⋯**。第二次開啟時會詢問能不能自動檢查；不會沒問過你就安裝更新，也會等正在進行的安裝結束才重新開啟。更新檔有簽章（Sparkle EdDSA）。

## 從 AppDeployX 升級

Trident 1.3 是 AppDeployX 的下一版，換了名稱和 bundle id。AppDeployX 1.2 不能自動更新，請手動安裝一次 Trident，或改用 Homebrew。

- 第一次開啟時會**複製** AppDeployX 的設定：群組、各 App 上次裝的手機、build 資料夾、「安裝後啟動」、同時安裝數量。最近用過的 App 會成為側欄的 App，依最近使用排 ⌘1、⌘2⋯。AppDeployX 的設定只讀不改，兩個可以並存（只有 `brew uninstall --cask --zap trident-ios` 會一併刪除它的設定）。
- `ForceBackend` 不會複製；macOS 會再問一次通知權限；`AppDeployX.app` 不會被自動移除。

完整說明（英文）：[Upgrading from AppDeployX 1.2](docs/upgrading-from-appdeployx.md)。

## 文件

以下文件目前只有英文版。

- [Using Trident](docs/usage.md)：操作步驟、快捷鍵、Wi‑Fi 手機、iOS 模擬器、build 從哪裡來
- [Troubleshooting](docs/troubleshooting.md)：各種安裝訊息的意思和處理方式
- [Advanced settings](docs/advanced-settings.md)：ios-deploy、指定安裝工具、同時安裝數量
- [Upgrading from AppDeployX 1.2](docs/upgrading-from-appdeployx.md)
- [Building from source](docs/building.md)：建置、測試、發版腳本、專案結構
- 版本說明：[1.6.0](docs/release-notes/1.6.0.md)、[1.5.0](docs/release-notes/1.5.0.md)、[1.4.1](docs/release-notes/1.4.1.md)、[1.4.0](docs/release-notes/1.4.0.md)、[1.3.0](docs/release-notes/1.3.0.md)、[1.2.0](docs/release-notes/1.2.0.md)、[1.1.0](docs/release-notes/1.1.0.md)（1.2.0 和 1.1.0 當時叫 AppDeployX），[CHANGELOG](CHANGELOG.md)（英文），[所有下載](https://github.com/g761007/trident-ios/releases)

## 常見問題

**要付費嗎？**
不用。Trident 免費，以 MIT 授權開放原始碼。

**跟 Apple 有關係嗎？**
沒有。Trident 是獨立專案，使用的是 Xcode 附帶的 `xcrun devicectl`。

**會自動安裝東西嗎？**
不會。你沒按「安裝」（⌘R）就什麼都不會裝。App 的更新也一定會先問你。

## 意見回饋

發現問題或有建議？請[開 issue](https://github.com/g761007/trident-ios/issues)。安裝失敗的話，在 Log 按「複製」把輸出貼上；不想公開的手機名稱等內容請先刪掉。

## 授權

MIT，詳見 [LICENSE](LICENSE)。

感謝 [ios-deploy](https://github.com/ios-control/ios-deploy)：這個 App 最早以它為基礎，現在仍用它支援較舊的手機。

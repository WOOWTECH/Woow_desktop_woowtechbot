# woowtechbot 桌面版（Mac／Ubuntu）

woowtechbot 是以開源專案 [OpenMausBot](https://github.com/milind-soni/OpenMausBot)（Apache-2.0）為基礎的 AI 團隊聊天程式。這個儲存庫建置它的桌面版：在你自己的電腦上執行內建伺服器與 AI 機器人，也可以連到你自架的 woowtechbot 伺服器（Home Assistant 外掛、Podman 或 PaaS 版）。

本儲存庫只放「上游原始碼要怎麼改」：固定的上游版本、補丁系列與建置流程。每次建置都從上游的公開原始碼開始，套上 `patches/` 裡的補丁，再打包成安裝檔。

## 下載與安裝

到 [Releases](https://github.com/WOOWTECH/Woow_desktop_woowtechbot/releases) 下載最新版：

| 系統 | 檔案 | 說明 |
| --- | --- | --- |
| Mac（Apple 晶片，M1 以後） | `woowtechbot-<版本>-arm64.dmg` | 打開 dmg，把 woowtechbot 拖到「應用程式」 |
| Mac（Intel） | `woowtechbot-<版本>-x64.dmg` | 同上 |
| Ubuntu 24.04（x86-64） | `woowtechbot-<版本>-x86_64.AppImage` 或 `woowtechbot-<版本>-amd64.deb` | 見下方 |
| Ubuntu 24.04（arm64） | `woowtechbot-<版本>-arm64.AppImage` 或 `woowtechbot-<版本>-arm64.deb` | 見下方 |

每個 Release 都附 `SHA256SUMS-*.txt`，下載後可以用 `sha256sum -c`（Mac 用 `shasum -a 256 -c`）核對。

### Mac

1. 打開 `.dmg`，把 **woowtechbot** 拖進「應用程式」資料夾。
2. 從「應用程式」開啟。正式 Release 由開發者憑證簽章並經 Apple 公證，可直接開啟。
3. 若是未簽章的測試建置（例如 Pull Request 產出的檔案），第一次開啟要在 Finder 對 app 按右鍵 →「打開」，或到「系統設定 → 隱私權與安全性」允許。
4. 讓機器人操作這台 Mac、語音輸入或螢幕擷取時，macOS 會逐項詢問權限；不需要的功能可以不允許。

### Ubuntu

**deb（建議）**

```sh
sudo apt install ./woowtechbot-<版本>-amd64.deb
```

用 `apt install`（不要用 `dpkg -i`）才會一併安裝相依套件。安裝後從應用程式選單開啟 **woowtechbot**，或在終端機執行 `woowtechbot`。移除：`sudo apt remove woowtechbot`。

**AppImage（免安裝）**

```sh
chmod +x woowtechbot-<版本>-x86_64.AppImage
./woowtechbot-<版本>-x86_64.AppImage
```

Ubuntu 24.04 不需要另外安裝 FUSE 2。

## 與自架伺服器版的關係

woowtechbot 有四種形式，介面、繁體中文翻譯與功能來自同一組補丁：

| 形式 | 在哪裡執行 | 適合 |
| --- | --- | --- |
| 桌面版（本儲存庫） | 你自己的 Mac 或 Ubuntu 電腦 | 一個人使用、機器人可操作這台電腦 |
| Home Assistant 外掛 | Home Assistant 主機 | 家裡或辦公室 24 小時開著 |
| Podman | 任何 Linux 主機 | 自己管理的伺服器 |
| PaaS | WOOWTECH 雲端平台 | 不想自己維護主機 |

桌面版本身就有一台內建伺服器（資料存在 `~/.openmausbot`）。也可以在 **設定 → 連線** 加入自架伺服器的網址，在同一個視窗切換「這台電腦」與伺服器。

## 和上游 OpenMausBot 的差異

- 名稱、圖示、安裝畫面、啟動畫面改為 woowtechbot，介面預設提供繁體中文。
- 自動更新只看本儲存庫的 Releases，不會連到上游的更新來源。
- 上游的付費雲端（MausBot Cloud 購買、方案升級、帳號導購）在這個版本隱藏、不提供。
- 使用統計（PostHog）與每日回報一律關閉；也不會自動向上游的「已連結應用程式」代管服務註冊（要連結應用程式時，填入你自己的 Composio 金鑰）。
- 「關於」頁保留上游的授權與作者聲明。

已知限制：

- 桌面版與上游 OpenMausBot 桌面程式共用 `~/.openmausbot`、`~/.config/openmausbot` 資料夾與 `openmausbot://` 連結，請不要在同一台電腦同時安裝兩者。
- 桌面版的發行版本（例如 0.1.8）和內含的 OpenMausBot 版本（例如 0.1.219）是兩個號碼。安裝檔、自動更新與 Release 用前者；程式內的「關於」與設定頁顯示後者，與伺服器、手機互通時也用後者。
- 手機配對與「安全連結」仍使用上游的帳號與轉送服務。顯示手機連線狀態時，程式會向該服務做一次不帶資料的健康檢查；登入並開啟安全連結後才會傳送帳號資料。
- 拼字檢查字典由 Electron 從 Google 的下載點取得；連接器的網站圖示透過 Google 的圖示服務載入。
- 在 Ubuntu 上，視窗沿用上游的桌面識別名稱（`com.openmausbot.app`），選單中顯示的名稱是 woowtechbot；deb 套件因此與上游的 `openmausbot` 套件互斥。

## 建置

```sh
scripts/prepare-source.sh ./src          # 取上游固定版本、去掉 enterprise/、依序套補丁並核對 sha256 與原始碼樹
scripts/build-desktop.sh ./src all-linux  # Ubuntu x64：安裝相依、品牌化、建置、打包 AppImage 與 deb
scripts/build-desktop.sh ./src all-mac    # 在 Mac 上：兩種架構的 dmg 與 zip（需要 Xcode 26）
```

需要 Node.js 24、corepack（pnpm 版本由上游的 `package.json` 指定）與 git。

- `core.lock.json`：上游版本與共用補丁（0006–0038，與伺服器版相同）的 sha256。
- `desktop.lock.json`：桌面版的版本號、桌面專用補丁（0040 起）的 sha256，以及套完所有補丁後應得到的原始碼樹。
- `branding/`：與伺服器版共用的品牌化工具（語言檔與介面文字、網頁圖示）；`branding/rebrand-electron.mjs` 產生 0041 的桌面程式文字。

### GitHub Actions

- `build.yml`：每個 Pull Request 與推送到 `main` 時，建置 Ubuntu x64／arm64（AppImage、deb）與 Mac arm64／x64（dmg、zip），只上傳成 workflow artifact，不發布。
- `release.yml`：推送 `v*` 標籤（須與 `desktop.lock.json` 的版本相同）時建置，並建立 **草稿** Release；由人確認後才發布。

Mac 簽章使用儲存庫的 Secrets：`APPLE_CERTIFICATE`（Developer ID 憑證 .p12 的 base64）、`APPLE_CERTIFICATE_PASSWORD`、`APPLE_API_KEY`（App Store Connect API 金鑰 .p8 的內容）、`APPLE_API_KEY_ID`、`APPLE_API_ISSUER`、`APPLE_TEAM_ID`。有這些 Secrets 時以 Developer ID 簽章、啟用 hardened runtime、公證並 staple；沒有時（例如來自 fork 的 Pull Request）改為 ad-hoc 簽章、不公證，建置不會失敗。

## 授權

Apache License 2.0，見 [LICENSE](LICENSE) 與 [NOTICE](NOTICE)。OpenMausBot 的著作權屬於 Milind Soni 與 OpenMausBot 貢獻者；OpenMausBot 與 MausBot 是上游專案的名稱，本專案未獲上游背書。

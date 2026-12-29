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

每個 Release 都附 `SHA256SUMS-*.txt`（列出帶版本號的安裝檔），下載後可以用 `sha256sum -c --ignore-missing SHA256SUMS-linux-x64.txt`（Mac 用 `shasum -a 256 -c --ignore-missing SHA256SUMS-mac.txt`）核對。不帶版本號的 `woowtechbot.AppImage`、`woowtechbot.dmg` 等是同一個檔案的複本，方便固定下載連結使用。

### Mac

1. 打開 `.dmg`，把 **woowtechbot** 拖進「應用程式」資料夾。
2. 從「應用程式」開啟。正式 Release 由開發者憑證簽章並經 Apple 公證，可直接開啟。
3. 若是未簽章的測試建置（例如 Pull Request 產出的檔案），第一次開啟要在 Finder 對 app 按右鍵 →「打開」，或到「系統設定 → 隱私權與安全性」允許。
4. 讓機器人操作這台 Mac、語音輸入或螢幕擷取時，macOS 會逐項詢問權限；不需要的功能可以不允許。

### Ubuntu

**deb（建議）**

```sh
sudo apt install ./woowtechbot-<版本>-amd64.deb    # arm64 電腦用 ./woowtechbot-<版本>-arm64.deb
```

建議用 `sudo apt install ./woowtechbot-*.deb`（檔名前面要有 `./`）：apt 會自動補上缺少的相依套件（例如 `libnotify4`、`libsecret-1-0`），再完成安裝設定。若改用 `sudo dpkg -i`，乾淨的 Ubuntu 常會因為缺相依套件停在「未設定」，要再執行 `sudo apt-get install -f` 補齊相依並完成設定。安裝後從應用程式選單開啟 **woowtechbot**，或在終端機執行 `woowtechbot`。移除：`sudo apt remove woowtechbot`。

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

桌面版本身就有一台內建伺服器（資料存在 `~/.openmausbot`）。也可以在 **設定 → 這個應用程式 → 你的電腦 → 連線到另一台電腦** 加入自架伺服器，在同一個視窗切換「這台電腦」與伺服器。

## 和上游 OpenMausBot 的差異

- 名稱、圖示、安裝畫面、啟動畫面、帳號頁標題改為 woowtechbot，介面預設提供繁體中文（包含「裝置」頁）。
- 「新增裝置」的手機卡片寫「用 MausBot 手機 App 掃描 QR 碼」：手機端用的是上游開源專案提供的 MausBot App，這個版本沒有自己的手機 App。
- 「關於」顯示「woowtechbot <桌面版版本>（核心 OpenMausBot <上游版本>）」；「GitHub」、「版本發布」與「傳送意見回饋」連到本儲存庫（首頁、Releases 與 Issues），另有「OpenMausBot」連到上游的儲存庫；上游的文件、授權連結與「以 OpenMausBot 開放原始碼專案為基礎打造（Apache License 2.0）」聲明保留。說明選單的「新功能」「傳送意見回饋」也連到本儲存庫。
- 自動更新只看本儲存庫的 Releases。內建伺服器不查上游的伺服器版本通道，也不下載上游的模型清單（使用這一版內建的清單）。
- 上游的付費雲端（MausBot Cloud 購買、方案升級、帳號導購）在這個版本隱藏、不提供。
- 使用統計（PostHog）與每日回報一律關閉，歡迎畫面不再顯示「分享匿名使用資料」選項；也不會自動向上游的「已連結應用程式」代管服務註冊（要連結應用程式時，填入你自己的 Composio 金鑰，或明確設定 `OMB_COMPOSIO_BROKER_URL`）。
- 連結使用自己的 `woowtechbot://`，不會搶走上游程式的 `openmausbot://`；程式設定資料夾（Ubuntu 的 `~/.config/woowtechbot`）與更新快取（`woowtechbot-updater`）也與上游分開。

## 會連到的上游網域

這個版本保留了幾項由上游 OpenMausBot 專案營運的服務，都只在你使用對應功能時才會連線。沒有登入安全連結、也沒有配對過的手機時，啟動程式不會連到其中任何一個（每次建置時，CI 只在 Ubuntu x64 實際啟動一次 AppImage 核對：全新的設定資料夾、沒有帳號，記錄啟動後 90 秒內查詢的網域；Mac 與 Ubuntu arm64 版本沒有這項啟動核對）：

| 網域 | 用途 | 什麼時候連線 |
| --- | --- | --- |
| `accounts.openmausbot.com` | 手機配對與「安全連結」的帳號服務 | 打開手機連線頁、或要登入安全連結時，先做一次健康檢查（`GET /healthz`，不帶帳號資料）；登入安全連結後才傳送帳號資料，之後每次啟動與定期也會檢查；配對過手機、手機連線開著時，啟動時也可能檢查 |
| `c-<代碼>.openmausbot.com`、`c-<代碼>.mausbot.si` | 手機與這台電腦之間的轉送位址 | 開啟安全連結、手機從外部連回這台電腦時 |
| `raw.githubusercontent.com`（`milind-soni/openmausbot-teams`） | 上游的團隊範本庫與範本圖片 | 你打開「團隊範本」瀏覽或匯入時 |
| `<頁面代碼>.mausbot.page` | 上游代管的機器人發布頁面 | 你打開別人分享的這類頁面連結時 |

其他對外連線：`github.com`（本儲存庫的 Releases，自動更新）；Electron／Chromium 內建功能會連 Google 的服務：拼字檢查字典（`redirector.gvt1.com`、`*.gvt1.com`）、元件與擴充功能更新（`update.googleapis.com`、`clients2.google.com`、`clients2.googleusercontent.com`）、`clientservices.googleapis.com`、`accounts.google.com`，網站圖示則透過 Google 的圖示服務載入（`www.google.com`、`*.gstatic.com`），這些在 CI 的全新啟動裡都看得到；以及你自己設定的 AI 服務與連接器。這個版本不會連到上游的伺服器版本通道、模型清單、使用統計（PostHog）、付費雲端或代管的連接器服務。

已知限制：

- 機器人與對話資料仍放在 `~/.openmausbot`（與上游 OpenMausBot 桌面程式相同的資料夾），請不要在同一台電腦同時安裝兩者。
- 桌面版的發行版本（例如 0.1.8）和內含的 OpenMausBot 版本（例如 0.1.219）是兩個號碼。安裝檔、自動更新、Release 與設定裡的「這個應用程式」用前者；「關於」兩個都顯示；與伺服器、手機互通及上游的新功能說明用後者。視窗切到自架伺服器（HA、Podman、PaaS）時，畫面是那台伺服器提供的網頁：伺服器也是 woowtechbot 0.1.8 以後的版本，設定與「關於」照樣顯示桌面版版本，「關於」另列連到的伺服器；較舊的伺服器（0.1.7 以前）不認得這個資訊，會顯示核心版本（例如 0.1.219）。
- 讀取 PDF 附件要有 `/usr/bin/pdftotext`（Ubuntu：`sudo apt install poppler-utils`），讀取 Excel（.xlsx）附件要用電腦上的 Python 3 與 openpyxl（Ubuntu：`sudo apt install python3-openpyxl`），兩者都要 `/usr/bin/prlimit`（Ubuntu 內建）。Mac 沒有 `/usr/bin/prlimit`，所以 Mac 版只讀 CSV、TSV、TXT、MD、JSON 等文字附件。缺讀取器時，機器人的工具說明只列這台電腦讀得到的格式，並直接說明讀不了 PDF 或 XLSX，不會猜內容。
- 「產生檔案」（generate_file，讓機器人直接做出 Word、PowerPoint、PDF、影片等）需要伺服器映像內建的轉檔工具，桌面版沒有附，所以機器人的工具清單裡沒有這項工具；要這個功能請用伺服器版。把電腦上已有的檔案傳給你（attach_file）不受影響。
- 自架伺服器的配對頁在手機瀏覽器上會顯示「在 MausBot 應用程式中開啟」，連結是 `openmausbot://`，開的是上游的 MausBot 手機 App，不是這個桌面版。桌面版要連自架伺服器，請用 **設定 → 這個應用程式 → 你的電腦 → 連線到另一台電腦**，貼上伺服器顯示的連結，或輸入它的位址和配對碼。
- 機器人設定裡的 LINE 卡片需要一個 LINE 連得到的公開 https 網址。桌面版只在這台電腦上收訊息，所以卡片會顯示「這台伺服器沒有公開的 https 網址，LINE 連不進來。」，按「連線」不會連到 LINE。要讓機器人在 LINE 回答客人，請用伺服器版。
- 在 Ubuntu 上，視窗沿用上游的桌面識別名稱（`com.openmausbot.app`，讓電腦操作功能認得自己的視窗），選單中顯示的名稱是 woowtechbot；deb 套件因此與上游的 `openmausbot` 套件互斥。

## 建置

```sh
scripts/prepare-source.sh ./src          # 取上游固定版本、去掉 enterprise/、依序套補丁並核對 sha256 與原始碼樹
scripts/build-desktop.sh ./src all-linux  # Ubuntu x64：安裝相依、品牌化、建置、打包 AppImage 與 deb
scripts/build-desktop.sh ./src all-mac    # 在 Mac 上：兩種架構的 dmg 與 zip（需要 Xcode 26）
```

需要 Node.js 24、corepack（pnpm 版本由上游的 `package.json` 指定）與 git。

- `core.lock.json`：上游版本與共用補丁（0006–0039，與伺服器版相同）的 sha256。
- `desktop.lock.json`：桌面版的版本號、桌面專用補丁（0040 起）的 sha256，以及套完所有補丁後應得到的原始碼樹。
- `branding/`：與伺服器版共用的品牌化工具（語言檔與介面文字、網頁圖示）；`branding/rebrand-electron.mjs` 產生 0041 的桌面程式文字。

### GitHub Actions

- `build.yml`：每個 Pull Request 與推送到 `main` 時，檢查補丁與隱私、在套用桌面補丁後跑上游的 Electron 單元測試，並建置 Ubuntu x64／arm64（AppImage、deb）與 Mac arm64／x64（dmg、zip），只上傳成 workflow artifact，不發布。
- `release.yml`：推送 `v*` 標籤（須與 `desktop.lock.json` 的版本相同）時建置，並建立 **草稿** Release；由人確認後才發布。

Mac 簽章使用儲存庫的 Secrets：`APPLE_CERTIFICATE`（Developer ID 憑證 .p12 的 base64）、`APPLE_CERTIFICATE_PASSWORD`、`APPLE_API_KEY`（App Store Connect API 金鑰 .p8 的內容）、`APPLE_API_KEY_ID`、`APPLE_API_ISSUER`、`APPLE_TEAM_ID`。有這些 Secrets 時以 Developer ID 簽章、啟用 hardened runtime、公證並 staple：先公證 app 並把票據 staple 到 app 上，再把這個 app 放進 dmg、重新簽 dmg，最後公證並 staple dmg，所以從 dmg 拖出來的 app 本身也帶票據（CI 會掛載 dmg 檢查裡面的 app）；沒有時（例如來自 fork 的 Pull Request）改為 ad-hoc 簽章、不公證，建置不會失敗。

## 授權

Apache License 2.0，見 [LICENSE](LICENSE) 與 [NOTICE](NOTICE)。OpenMausBot 的著作權屬於 Milind Soni 與 OpenMausBot 貢獻者；OpenMausBot 與 MausBot 是上游專案的名稱，本專案未獲上游背書。

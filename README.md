**[Russian 🇷🇺](#русский)**

# Padverge

Padverge is a macOS menu bar app that turns the edges and corners of your MacBook’s built-in trackpad into controls for your Mac. Swipe along an edge to adjust a level, or touch a corner to run an action. Corner gestures work with a light touch and require no mechanical click.

## Installation

The beta archive is for MacBooks with **Apple Silicon and macOS 14 or later**. Display brightness, keyboard backlight, and volume control depend on your hardware and audio output.

1. On the [GitHub Releases page](https://github.com/fromtimo/Padverge/releases), open the beta release and download `Padverge-v0.9-beta.zip` under **Assets**.
2. Unzip the archive and drag `Padverge.app` into the **Applications** folder (`/Applications`).
3. Open **Padverge** from **Applications**. If macOS says it can’t check the app for malicious software, dismiss the alert. Open **System Settings → Privacy & Security**, scroll down to **Security**, click **Open Anyway** for Padverge, and confirm. Use this option for the copy you downloaded from the official release. [Apple Support](https://support.apple.com/en-us/102445)
4. Follow the first-launch walkthrough to grant the permission for gestures. Depending on your macOS version, it’s under **Accessibility** or **System & App Protection Override** in **Privacy & Security**. Once access is granted, open Padverge Settings from the walkthrough and configure gestures on the **Trackpad** tab.

## What it does

### Edge gestures

| Default edge | Action |
| --- | --- |
| Left | Adjust display brightness |
| Right | Adjust volume |
| Top | Adjust keyboard backlight |
| Bottom | Control media playback |

Reassign any edge or set it to **No Action**. Hold **⌘ Command** during a continuous adjustment for 1% steps. On the media edge, swipe right to left for the next track or left to right for the previous track. Double-tap the media edge to play or pause. Track skipping depends on the playback state that macOS or the player’s audio output reports.

### Corner gestures

Assign up to **12 independent actions** across four corners. Each corner supports a single tap, a double tap, and a hold of **1, 2, or 3 seconds**. All corner actions start unassigned.

- Open Mission Control or Spotlight, or show the desktop.
- Open Notification Center or Control Center.
- Open a Quick Note in Apple Notes.
- Lock your Mac or turn off the display.
- Choose **Restart Mac…** or **Shut Down Mac…** to open the macOS confirmation dialog. Cancel before the countdown ends to keep working.
- Mute sound and restore the previous volume with the same gesture.
- Take a screenshot of the entire screen or a selected area.
- Launch an installed application or send a keyboard shortcut recorded in Padverge.

### Settings and menu bar

- Resize the four edge zones and four corner zones independently. The active-zone editor shows live touches so you can test the layout before saving.
- Pause gestures automatically in selected applications. Each exception can be toggled separately.
- See current display brightness, volume, and keyboard backlight in the menu bar panel. Pause or resume gestures, open Settings, or quit from the same panel.
- Enable haptic feedback and on-screen adjustment indicators, require **⌥ Option** to activate gestures, or launch Padverge at login.
- Choose the system, light, or dark theme. The interface is available in English and Russian, and a language change takes effect after restarting.
- On first launch, an interactive walkthrough demonstrates gestures and guides you through the system permission required to use them.

## Build from source

To build from this repository, use Xcode with its macOS SDK and command-line tools. From the repository root, run the following commands to build and open the locally signed app.

```sh
./build.sh
open build/Padverge.app
```

## Implementation

The interface uses SwiftUI for Settings, onboarding, and the menu bar panel, with AppKit managing windows and application activation. An Objective-C gesture engine processes touch frames from Apple’s private MultitouchSupport framework. Core Graphics handles pointer control and keyboard events, Core Audio handles volume, and system services handle media commands, screenshots, and other actions. Apple’s private brightness frameworks provide display and keyboard backlight control. Preferences are stored locally in `UserDefaults`, and touch processing runs on the Mac.

---

## Русский

Padverge — утилита для macOS, которая превращает кромки и углы встроенного трекпада MacBook в элементы управления. Проведи пальцем вдоль кромки, чтобы изменить уровень, или коснись угла, чтобы выполнить действие. Для угловых жестов достаточно лёгкого касания поверхности.

### Установка

Архив беты рассчитан на MacBook с **Apple Silicon и macOS 14 или новее**. Регулировка яркости, подсветки клавиатуры и громкости зависит от оборудования и выбранного аудиовыхода.

1. Открой бета-релиз на [странице GitHub Releases](https://github.com/fromtimo/Padverge/releases) и скачай `Padverge-v0.9-beta.zip` из раздела **Assets**.
2. Распакуй архив и перенеси `Padverge.app` в системную папку **«Программы»** (`/Applications`).
3. Открой **Padverge** из папки **«Программы»**. Если появится предупреждение **«Программу не удаётся проверить на наличие вредоносного ПО»**, закрой его. Открой **«Системные настройки» → «Конфиденциальность и безопасность»**, прокрути вниз до раздела **«Безопасность»**, нажми **«Подтвердить вход»** рядом с сообщением о Padverge и подтверди открытие. Используй эту кнопку для копии, скачанной из официального релиза. [Служба поддержки Apple](https://support.apple.com/ru-ru/102445)
4. Следуй подсказкам при первом запуске, чтобы выдать разрешение для жестов. В зависимости от версии macOS нужный раздел в **«Конфиденциальности и безопасности»** называется **«Универсальный доступ»** или **«Обход защиты системы и приложений»**. После выдачи доступа открой настройки Padverge из окна первого запуска и настрой жесты на вкладке **«Трекпад»**.

### Жесты по кромкам

| Кромка по умолчанию | Действие |
| --- | --- |
| Левая | Регулировка яркости экрана |
| Правая | Регулировка громкости |
| Верхняя | Регулировка подсветки клавиатуры |
| Нижняя | Управление мультимедиа |

Каждой кромке можно назначить другое действие или выбрать **«Без действия»**. Удерживай **⌘ Command** во время регулировки для шага в 1 %. На кромке мультимедиа свайп справа налево включает следующий трек, слева направо — предыдущий. Двойное касание ставит воспроизведение на паузу или продолжает его. Переключение треков зависит от состояния воспроизведения, которое сообщает macOS или аудиовыход плеера.

### Жесты по углам

Можно настроить до **12 независимых действий**. У каждого угла есть одинарное касание, двойное касание и удержание на **1, 2 или 3 секунды**. По умолчанию действия в углах не назначены.

- Открыть Mission Control или Spotlight либо показать рабочий стол.
- Открыть Центр уведомлений или Центр управления.
- Открыть быструю заметку в приложении Apple «Заметки».
- Заблокировать Mac или выключить экран.
- Выбрать «Перезагрузить Mac…» или «Выключить Mac…», чтобы открыть системное окно подтверждения. Чтобы продолжить работу, нажмите «Отменить» до конца обратного отсчёта.
- Заглушить звук и повторным жестом вернуть прежнюю громкость.
- Сделать снимок всего экрана или выбранной области.
- Запустить установленное приложение или выполнить записанное в Padverge сочетание клавиш.

### Настройки и строка меню

- Меняй размеры каждой кромки и каждого угла отдельно. Редактор активных зон показывает касания в реальном времени, поэтому разметку можно проверить до сохранения.
- Добавляй приложения, в которых жесты автоматически приостанавливаются. Каждое исключение можно включать и выключать отдельно.
- Смотри текущие уровни яркости, громкости и подсветки в панели строки меню. Там же можно приостановить или возобновить жесты, открыть настройки и завершить работу утилиты.
- Включай тактильную отдачу и экранные индикаторы регулировки, требуй удержания **⌥ Option** для активации жестов или настрой запуск при входе в систему.
- Выбирай системную, светлую или тёмную тему. Интерфейс доступен на русском и английском, смена языка применяется после перезапуска.
- При первом запуске онбординг показывает примеры жестов и помогает выдать системное разрешение.

### Сборка из исходников

Для сборки нужны Xcode, macOS SDK и инструменты командной строки. Запусти [команды сборки](#build-from-source) из корня репозитория.

### Техническая реализация

Настройки, онбординг и панель строки меню написаны на SwiftUI. За окна и активацию приложения отвечает AppKit. Движок на Objective-C распознаёт жесты по кадрам касаний из закрытого фреймворка Apple MultitouchSupport. Core Graphics управляет курсором и событиями клавиатуры, Core Audio регулирует громкость, а системные сервисы выполняют мультимедийные команды и снимки экрана. Для яркости и подсветки используются закрытые фреймворки Apple. Настройки хранятся локально в `UserDefaults`, а касания обрабатываются на Mac.

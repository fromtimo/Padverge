**[Перейти к русской версии](#русский)**

# TrackpadLight

TrackpadLight is a macOS menu bar app that turns the edges and corners of your MacBook’s built-in trackpad into controls for your Mac. Swipe along an edge to adjust a level, or touch a corner to run an action. Corner gestures work with a light touch and require no mechanical click.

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
- Mute sound and restore the previous volume with the same gesture.
- Take a screenshot of the entire screen or a selected area.
- Launch an installed application or send a keyboard shortcut recorded in TrackpadLight.

### Settings and menu bar

- Resize the four edge zones and four corner zones independently. The active-zone editor shows live touches so you can test the layout before saving.
- Pause gestures automatically in selected applications. Each exception can be toggled separately.
- See current display brightness, volume, and keyboard backlight in the menu bar panel. Pause or resume gestures, open Settings, or quit from the same panel.
- Enable haptic feedback and on-screen adjustment indicators, require **⌥ Option** to activate gestures, or launch TrackpadLight at login.
- Choose the system, light, or dark theme. The interface is available in English and Russian, and a language change takes effect after restarting.
- On first launch, an interactive walkthrough demonstrates gestures and guides you through the system permission required to use them.

## Getting started

TrackpadLight targets **macOS 14 or later** and uses the built-in MacBook trackpad. Display brightness, keyboard backlight, and volume control depend on the connected hardware and audio output.

To build from this repository, use Xcode with its macOS SDK and command-line tools. From the repository root, run the following commands to build the app, copy its artwork, and sign the resulting bundle for local use.

```sh
./build.sh
cp Resources/TrackpadLight.icns Resources/OnboardingLogo.png build/TrackpadLight.app/Contents/Resources/
codesign --force --sign - build/TrackpadLight.app
open build/TrackpadLight.app
```

Follow the on-screen onboarding to grant access. Depending on your macOS version, the relevant section in **Privacy & Security** is **Accessibility** or **System & App Protection Override**. After granting access, open TrackpadLight Settings from the onboarding window and configure your gestures on the **Trackpad** tab.

## Implementation

The interface uses SwiftUI for Settings, onboarding, and the menu bar panel, with AppKit managing windows and application activation. An Objective-C gesture engine processes touch frames from Apple’s private MultitouchSupport framework. Core Graphics handles pointer control and keyboard events, Core Audio handles volume, and system services handle media commands, screenshots, and other actions. Apple’s private brightness frameworks provide display and keyboard backlight control. Preferences are stored locally in `UserDefaults`, and touch processing runs on the Mac.

---

## Русский

TrackpadLight — утилита для macOS, которая превращает кромки и углы встроенного трекпада MacBook в элементы управления. Проведи пальцем вдоль кромки, чтобы изменить уровень, или коснись угла, чтобы выполнить действие. Для угловых жестов достаточно лёгкого касания поверхности.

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
- Заглушить звук и повторным жестом вернуть прежнюю громкость.
- Сделать снимок всего экрана или выбранной области.
- Запустить установленное приложение или выполнить записанное в TrackpadLight сочетание клавиш.

### Настройки и строка меню

- Меняй размеры каждой кромки и каждого угла отдельно. Редактор активных зон показывает касания в реальном времени, поэтому разметку можно проверить до сохранения.
- Добавляй приложения, в которых жесты автоматически приостанавливаются. Каждое исключение можно включать и выключать отдельно.
- Смотри текущие уровни яркости, громкости и подсветки в панели строки меню. Там же можно приостановить или возобновить жесты, открыть настройки и завершить работу утилиты.
- Включай тактильную отдачу и экранные индикаторы регулировки, требуй удержания **⌥ Option** для активации жестов или настрой запуск при входе в систему.
- Выбирай системную, светлую или тёмную тему. Интерфейс доступен на русском и английском, смена языка применяется после перезапуска.
- При первом запуске онбординг показывает примеры жестов и помогает выдать системное разрешение.

### Начало работы

TrackpadLight рассчитан на **macOS 14 и новее** и использует встроенный трекпад MacBook. Регулировка яркости, подсветки клавиатуры и громкости зависит от оборудования и выбранного аудиовыхода.

Для сборки нужны Xcode, macOS SDK и инструменты командной строки. Запусти [команды сборки](#getting-started) из корня репозитория.

Пройди онбординг и выдай разрешение. В зависимости от версии macOS в разделе **«Конфиденциальность и безопасность»** оно называется **«Универсальный доступ»** или **«Обход защиты системы и приложений»**. После выдачи доступа открой настройки из окна онбординга и настрой жесты на вкладке **«Трекпад»**.

### Техническая реализация

Настройки, онбординг и панель строки меню написаны на SwiftUI. За окна и активацию приложения отвечает AppKit. Движок на Objective-C распознаёт жесты по кадрам касаний из закрытого фреймворка Apple MultitouchSupport. Core Graphics управляет курсором и событиями клавиатуры, Core Audio регулирует громкость, а системные сервисы выполняют мультимедийные команды и снимки экрана. Для яркости и подсветки используются закрытые фреймворки Apple. Настройки хранятся локально в `UserDefaults`, а касания обрабатываются на Mac.

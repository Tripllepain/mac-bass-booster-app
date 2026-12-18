# BassBooster

[English](#english) | [Українська](#українська)

---

## English

**BassBooster** is a native macOS menu bar utility built with Swift, SwiftUI, and Core Audio Process Taps (`AudioHardwareCreateProcessTap` + `CATapDescription`) that enhances system-wide bass in real time without any third-party virtual audio drivers (no BlackHole required).

### Key Features

- **Zero-allocation real-time stereo DSP chain**:
  - **Sub-sonic High-Pass Filter**: `25 Hz` / `40 Hz` / `55 Hz` to remove inaudible rumble and preserve speaker headroom.
  - **Low-Shelf Bass Boost**: `0` to `+15 dB` with adjustable cutoff frequency (`45` – `180 Hz`).
  - **Sub-Bass Punch (`55 Hz`)**: `0` to `+8 dB` peaking boost for extra low-end impact.
  - **Anti-Mud (`260 Hz`)**: optional `-2.5 dB` cut to keep vocals and mids clean.
  - **Preamp (`-12` – `0 dB`)** and **Smart Peak Limiter** to prevent digital clipping and distortion.
- **6 built-in presets**: Flat, Warm, Deep Bass, Club / Trap, Mac Speakers, and Extreme.
- **Bilingual UI**: English by default with instant switching to Ukrainian (`EN | UA`) in the popover footer.
- **Live visualization**: logarithmic `20 Hz – 20 kHz` EQ curve and real-time bass energy, output peak, and limiter gain-reduction meters.
- **Seamless device handling**: automatically follows default output device switches (built-in speakers, headphones, external DACs) and excludes its own process to prevent feedback loops.

### Requirements

- macOS 14.2 or later (Apple Silicon `arm64`)
- Xcode Command Line Tools (`swiftc`, `codesign`, `plutil`)

### Build & Run

```bash
./build_app.sh
open build/BassBooster.app
```

> [!NOTE]
> On first enable, macOS will ask for **System Audio Recording Only** permission (*System Settings → Privacy & Security → System Audio Recording Only*). After granting access, click **Try Again** in the BassBooster popover if needed.

### Running Tests

```bash
./run_tests.sh
```

### Project Structure

```text
BassBooster/
├── Sources/
│   ├── DSP/        # Biquad filters and real-time stereo DSP processor
│   ├── Audio/      # Core Audio Process Tap & private Aggregate Device engine
│   ├── UI/         # SwiftUI menu bar popover, EQ curve, and AppState
│   └── App/        # NSApplicationDelegate, status bar item, and entry point
├── Resources/
│   ├── AppIcon.icns        # macOS application icon
│   ├── generate_icon.swift # CoreGraphics icon generator script
│   └── Info.plist          # Bundle metadata and NSAudioCaptureUsageDescription
├── Tests/
│   └── DSPTests.swift
├── build_app.sh    # Builds and ad-hoc signs build/BassBooster.app
└── run_tests.sh    # Compiles and runs DSP unit tests
```

---

## Українська

**BassBooster** — це нативна macOS-утиліта для меню-бару, написана на Swift, SwiftUI та Core Audio Process Taps (`AudioHardwareCreateProcessTap` + `CATapDescription`), яка підсилює системні баси в реальному часі без сторонніх віртуальних аудіодрайверів (BlackHole не потрібен).

### Основні можливості

- **Стерео DSP-ланцюжок реального часу без алокацій пам'яті**:
  - **Сабсонік-фільтр (HPF)**: `25 Hz` / `40 Hz` / `55 Hz` — обрізає нечутний інфразвук, щоб динаміки не захлинались.
  - **Low-Shelf підсилення басу**: від `0` до `+15 dB` з налаштуванням частоти зрізу (`45` – `180 Hz`).
  - **Саб-бас удар (`55 Hz`)**: додатковий пік від `0` до `+8 dB`.
  - **Чистий вокал (Anti-Mud)**: опціональне приглушення `-2.5 dB` на `260 Hz`, щоб прибрати «бубніння».
  - **Преамп (`-12` – `0 dB`)** та **розумний піковий лімітер** для захисту від кліпінгу й хрипу.
- **6 вбудованих пресетів**: *Плоский*, *Теплий*, *Глибокий бас*, *Клуб / Trap*, *Динаміки Mac*, *Максимум*.
- **Двомовний інтерфейс**: англійська за замовчуванням із миттєвим перемиканням на українську (`EN | UA`) у нижній панелі програми.
- **Візуалізація наживо**: логарифмічна крива АЧХ `20 Hz – 20 kHz` і індикатори рівня басу, виходу та спрацювання лімітера в реальному часі.
- **Автоматична робота з пристроями**: підхоплює зміну пристрою виведення за замовчуванням (вбудовані динаміки, навушники, зовнішні DAC) та виключає власний процес із перехоплення, щоб уникнути петлі зворотного зв'язку.

### Вимоги

- macOS 14.2 або новіша (Apple Silicon `arm64`)
- Xcode Command Line Tools (`swiftc`, `codesign`, `plutil`)

### Збірка та запуск

```bash
./build_app.sh
open build/BassBooster.app
```

> [!NOTE]
> При першому ввімкненні macOS попросить дозвіл **Запис системного аудіо** (*Системні параметри → Приватність і безпека → Запис системного аудіо*). Після надання доступу натисни **«Спробувати знову»** у вікні BassBooster, якщо це знадобиться.

### Запуск тестів

```bash
./run_tests.sh
```

### Структура проєкту

```text
BassBooster/
├── Sources/
│   ├── DSP/        # Біквадратні фільтри та стерео DSP-процесор реального часу
│   ├── Audio/      # Рушій Core Audio Process Tap та приватного Aggregate Device
│   ├── UI/         # SwiftUI інтерфейс для трею, крива EQ та AppState
│   └── App/        # NSApplicationDelegate, іконка в меню-барі та точка входу
├── Resources/
│   ├── AppIcon.icns        # Іконка застосунку macOS
│   ├── generate_icon.swift # Скрипт генерації іконки на CoreGraphics
│   └── Info.plist          # Метадані бандлу та NSAudioCaptureUsageDescription
├── Tests/
│   └── DSPTests.swift
├── build_app.sh    # Збірка та ad-hoc підпис build/BassBooster.app
└── run_tests.sh    # Компіляція та запуск DSP юніт-тестів
```

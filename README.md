# ROS 2 Global Simülasyon Kontrol Merkezi (Linux & WSL2 — TurtleBot3)

Hem **gerçek Linux (Native Ubuntu/Debian — X11 & Wayland)** hem de **Windows WSL2 (WSLg)** üzerinde; **NVIDIA CUDA olan veya olmayan (Intel/AMD/CPU-only)** tüm sistemlerde **ROS 2**, **Gazebo**, **RViz2**, **Cartographer / SLAM Toolbox**, **Nav2** ve **Otonom Devriye** simülasyonlarını tek bir interaktif bash arayüzünden kurmak, doğrulamak ve yönetmek için hazırlanmış global kontrol merkezi.

> **Önemli Zorunluluk:** Çoklu simülasyon terminalleri ve pencere yönetimi için **`xterm` zorunludur**. Betik, `xterm` eksikse başlangıçta veya kurulum menüsünden (`3 -> 0`) otomatik kurulum teklif eder; `xterm` kurulmadan GUI/simülasyon pencereleri başlatılmaz.

## Özellikler

- **Otomatik Platform & Donanım Algılama:**
  - **Gerçek Linux (Native) vs WSL2:** WSL2'de `/usr/lib/wsl/lib` ve NVIDIA varsa `MESA_D3D12_DEFAULT_ADAPTER_NAME=NVIDIA` uygular; gerçek Linux'ta WSL/D3D12 değişkenlerini hiç kullanmaz, Wayland oturumunda Qt/Gazebo uyumluluğu için XWayland (`xcb`) ayarlar.
  - **CUDA Opsiyoneldir:** NVIDIA GPU + CUDA varsa otomatik algılar ve PATH/LD_LIBRARY_PATH'e ekler; CUDA veya NVIDIA ekran kartı **olmayan** (Intel/AMD/CPU) bilgisayarlarda hata vermeden CPU/Mesa OpenGL modunda sorunsuz çalışır.
  - **Dinamik ROS 2 Dağıtımı:** Kurulu ROS 2 sürümünü (`/opt/ros/*`) veya Ubuntu kod adına göre (`jammy` → `humble`, `noble` → `jazzy`, `focal` → `foxy`) doğru dağıtımı otomatik seçer.
- **Tek Dosya, Sıfır Müdahale:** Mevcut `~/.bashrc` ve diğer `.sh` betiklerine dokunmadan tüm ortam değişkenlerini oturum bazlı hazırlar.
- **Sistem, XTerm, GPU & ROS 2 Tanılama (`--check`):** Platform, ekran sunucusu (X11/Wayland/WSLg), zorunlu `xterm`, GPU/CUDA/OpenGL renderer, ROS 2 paketleri, `~/ros2_ws` ve `~/haritalar` durumunu tek bakışta raporlar.
- **Adım Adım Kurulum & Test:**
  - Zorunlu `xterm` kurulumu ve canlı `xterm` + OpenGL (`glxinfo`) pencere testi
  - NVIDIA GPU varsa platforma uygun (`wsl-ubuntu` / `ubuntu2204` / `ubuntu2404`) CUDA Toolkit kurulumu; NVIDIA yoksa atlama uyarısı
  - ROS 2 temel kurulumu, Gazebo/TurtleBot3, SLAM, Nav2 ve `ros-gz` paket gruplarını eksikleri bulup onay alarak kurma
  - `~/ros2_ws` oluşturma ve derleme (`colcon build`, `--symlink-install`, tek paket)
- **Hazır Simülasyon Senaryoları:**
  1. **Temel Simülasyon:** Gazebo + RViz2 + RQt Robot Steering veya Klavye Teleop
  2. **SLAM Haritalama (`[s]` Kısayolu ile Canlı Harita Kayıt):** Gazebo + Cartographer SLAM / SLAM Toolbox + RQt / Teleop; tarama sürerken SLAM'ı kapatmadan tek tuşla **`s`** ile haritayı `~/haritalar/` altına kaydedip doğrudan aktif Nav2 haritası olarak atayabilme
  3. **Nav2 Otonom Navigasyon:** Gazebo + Nav2 + RViz2 (kayıtlı harita ve özel parametre `.yaml` ile)
  4. **Otonom Devriye:** Gazebo + Nav2 + `engel_kacis/nav2_devriye` Python düğümü
- **Her Adımda Yerleşik `[IPUCU]` Rehberi:** Ana menüde, alt menülerde ve senaryolar çalışırken hangi anda ne yapılması gerektiğini adım adım gösterir.
- **Manuel / Modüler Bileşen Başlatıcı:** Gazebo, RViz2, RQt, Teleop, Cartographer, SLAM Toolbox, Nav2, `nav2_devriye`, **Harita Kaydet (`[9]` veya `[s]`)**, topic/node kontrolü ve hazır ROS 2 `xterm` penceresini tek tek açabilme.

## Gereksinimler

- **İşletim Sistemi:** Gerçek Linux (Ubuntu 22.04 / 24.04 önerilir) **veya** Windows 10/11 + WSL2 (WSLg etkin)
- **Zorunlu:** `xterm` (eksikse betik içinden otomatik kurulur) ve aktif bir grafik oturumu (`X11`, `Wayland` veya `WSLg`)
- **Opsiyonel:** NVIDIA GPU + CUDA (yoksa Intel/AMD/CPU OpenGL ile çalışır)

## Kurulum ve Kullanım

```bash
git clone https://github.com/bruhmomentumtr/ros2-wsl2-cuda-installer-burger.git
cd ros2-wsl2-cuda-installer-burger
chmod +x ros2_merkez.sh
```

İnteraktif kontrol merkezini başlatın:

```bash
./ros2_merkez.sh
```

Doğrudan hızlı sistem, XTerm, GPU/OpenGL ve ROS 2 sağlık kontrolü çalıştırmak için:

```bash
./ros2_merkez.sh --check
```

## Menü Haritası

| Seçenek | Açıklama |
| :---: | :--- |
| `1` | Sistem, Platform, XTerm (Zorunlu), GPU/CUDA & ROS 2 Sağlık Kontrolü |
| `2` | GPU, CUDA (Opsiyonel) & Grafik (OpenGL) / XTerm Pencere Testi |
| `3` | ROS 2 & Simülasyon Paketleri Kurulumu (`0` Zorunlu XTerm dahil) |
| `4` | ROS 2 Workspace (`~/ros2_ws`) Hazırlama & Derleme (`colcon build`) |
| `5` | Temel Simülasyon (Gazebo + RViz2 + RQt / Teleop) |
| `6` | SLAM Haritalama (`[s]` kısayolu ile canlı harita kaydetme) |
| `7` | Nav2 Otonom Navigasyon (Kayıtlı Harita + RViz2) |
| `8` | Otonom Devriye (`engel_kacis/nav2_devriye`) |
| `9` | Tek Tek Modüler Bileşen Başlatıcı (`[s]`/`[9]` Harita Kaydet / Hazır Terminal) |
| `10` | Simülasyon Ayarları (Model, Dünya, Harita, RMW, Süreler) |
| `11` | Aktif ROS 2 / Gazebo Süreçlerini Listele & Temizle |

## Hızlı Akış Rehberi

- **İlk kurulum / sıfır Linux veya WSL2 makine:** `1` (Sağlık Kontrolü) → `3` (`0` Zorunlu XTerm + `1` ROS 2 + `6` Tüm Paketler) → `2` (`3` OpenGL & XTerm Testi)
- **Ayrı dünyada yeni harita çıkarıp Nav2 çalıştırma:**
  1. `10` (Ayarlar) → istediğin Gazebo dünyasını seç (örn. `turtlebot3_house`)
  2. `6` (SLAM Haritalama) → robotu gezdirip harita netleşince terminalde **`s`** tuşuna basarak haritayı kaydet ve aktif harita olarak onayla
  3. **`k`** ile SLAM'ı kapat → `7` (Nav2) ile yeni haritada `2D Pose Estimate` + `Nav2 Goal` vererek otonom sürüşü başlat

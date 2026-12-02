# ROS 2 Humble + CUDA + WSL2 Simülasyon Kontrol Merkezi (TurtleBot3 Burger)

WSL2 (Ubuntu 22.04) üzerinde **ROS 2 Humble**, **NVIDIA CUDA / WSLg D3D12 GPU hızlandırma**, **Gazebo**, **RViz2**, **Cartographer / SLAM Toolbox**, **Nav2** ve **Otonom Devriye** simülasyonlarını tek bir interaktif bash arayüzünden kurmak, doğrulamak ve manuel/senaryo bazlı yönetmek için hazırlanmış kontrol merkezi.

## Özellikler

- **Tek Dosya, Sıfır Bağımlılık Müdahalesi:** Mevcut `~/.bashrc` ve diğer `.sh` betiklerine dokunmadan oturum içi tüm ROS 2, Gazebo, CUDA ve WSLg ortam değişkenlerini (`RMW_IMPLEMENTATION=rmw_cyclonedds_cpp`, `MESA_D3D12_DEFAULT_ADAPTER_NAME=NVIDIA`, `QT_QPA_PLATFORM=xcb`, `GDK_BACKEND=x11`) otomatik hazırlar.
- **Sistem & Donanım Tanılama (`--check`):** Ubuntu/WSL2, `DISPLAY`/`WAYLAND_DISPLAY`, `nvidia-smi`, `nvcc`, OpenGL D3D12 renderer, kurulu ROS 2 paketleri, `~/ros2_ws` ve `~/haritalar` durumunu tek bakışta raporlar.
- **Adım Adım Kurulum & Hazırlık:**
  - CUDA Toolkit (WSL-Ubuntu 22.04) kontrol ve isteğe bağlı kurulum
  - ROS 2 Humble temel kurulumu, Gazebo/TurtleBot3, SLAM (Cartographer & SLAM Toolbox), Nav2 ve `ros-gz` paket gruplarını eksikleri tespit edip onay alarak kurma
  - `~/ros2_ws` workspace derleme (`colcon build`, `--symlink-install`, tek paket)
- **Hazır Simülasyon Senaryoları:**
  1. **Temel Simülasyon:** Gazebo + RViz2 + RQt Robot Steering veya Klavye Teleop
  2. **SLAM Haritalama (`[s]` Kısayolu ile Anında Harita Kayıt):** Gazebo + Cartographer SLAM / SLAM Toolbox + RQt / Teleop; tarama sürerken SLAM'ı kapatmadan tek tuşla **`s`** ile haritayı `~/haritalar/` altına kaydedip doğrudan aktif Nav2 haritası olarak atayabilme
  3. **Nav2 Otonom Navigasyon:** Gazebo + Nav2 + RViz2 (kayıtlı harita ve özel parametre `.yaml` ile)
  4. **Otonom Devriye:** Gazebo + Nav2 + `engel_kacis/nav2_devriye` Python düğümü
- **Her Adımda Yerleşik `[IPUCU]` Rehberi:** Ana menüde, alt menülerde ve senaryo çalışırken hangi anda ne yapılması gerektiğini adım adım gösterir.
- **Manuel / Modüler Bileşen Başlatıcı:** Gazebo, RViz2, RQt, Teleop, Cartographer, SLAM Toolbox, Nav2, `nav2_devriye`, **Harita Kaydet (`[9]` veya `[s]`)**, topic/node kontrolü ve hazır ROS 2 + CUDA `xterm` penceresini tek tek açabilme.
- **Esnek Süreç Kontrolü:** Senaryoları çalıştırdıktan sonra SLAM'da `s` ile harita kaydedebilir, `k` / `Ctrl+C` ile temizce kapatıp ana menüye dönebilir veya `m` ile süreçleri açık bırakarak ana menüden ek işlemler yapabilirsiniz.
- **Canlı Ayarlar:** TurtleBot3 modeli (`burger`, `waffle`, `waffle_pi`), Gazebo dünyası (`turtlebot3_world`, `turtlebot3_house`, `empty_world`, `dqn_stage1..4`), aktif harita/parametre dosyası, RMW ve bekleme süreleri menüden değiştirilebilir.

## Gereksinimler

- Windows 10/11 + **WSL2 (Ubuntu 22.04 LTS)** ve WSLg etkin
- Windows tarafında güncel NVIDIA ekran kartı sürücüsü (CUDA/WSL desteği için)
- `bash`, `curl`, `sudo` (eksik apt paketleri kurulacaksa)

## Kurulum ve Kullanım

Repoyu klonlayıp betiğe çalıştırma izni verin:

```bash
git clone https://github.com/bruhmomentumtr/ros2-wsl2-cuda-installer-burger.git
cd ros2-wsl2-cuda-installer-burger
chmod +x ros2_merkez.sh
```

İnteraktif kontrol merkezini başlatın:

```bash
./ros2_merkez.sh
```

Sadece hızlı sistem, GPU/CUDA ve ROS 2 sağlık kontrolü çalıştırmak için:

```bash
./ros2_merkez.sh --check
```

## Menü Haritası

| Seçenek | Açıklama |
| :---: | :--- |
| `1` | Sistem, ROS 2, CUDA & WSLg Sağlık Kontrolü |
| `2` | CUDA & WSL2 GPU Ortamı Hazırlama / OpenGL Testi |
| `3` | ROS 2 Humble & Simülasyon Paketleri Kurulum / Eksik Tamamlama |
| `4` | ROS 2 Workspace (`~/ros2_ws`) Derleme (`colcon build`) |
| `5` | Temel Simülasyon (Gazebo + RViz2 + RQt / Teleop) |
| `6` | SLAM Haritalama (`[s]` kısayolu ile canlı harita kaydetme) |
| `7` | Nav2 Otonom Navigasyon (Kayıtlı Harita + RViz2) |
| `8` | Otonom Devriye (`engel_kacis/nav2_devriye`) |
| `9` | Tek Tek Modüler Bileşen Başlatıcı (`[s]`/`[9]` Harita Kaydet / Hazır Terminal) |
| `10` | Simülasyon Ayarları (Model, Dünya, Harita, RMW, Süreler) |
| `11` | Aktif ROS 2 / Gazebo Süreçlerini Listele & Temizle |

## Hızlı Akış Rehberi

- **İlk kurulum / doğrulama:** `1` (Sağlık Kontrolü) → `2` (CUDA/OpenGL) → `3` (Eksik ROS 2 Paketleri) → `4` (`ros2_ws` Derleme)
- **Ayrı dünyada yeni harita çıkarıp Nav2 çalıştırma:**
  1. `10` (Ayarlar) → istediğin Gazebo dünyasını seç (örn. `turtlebot3_house`)
  2. `6` (SLAM Haritalama) → robotu gezdirip harita netleşince terminalde **`s`** tuşuna basarak haritayı kaydet ve aktif harita olarak onayla
  3. **`k`** ile SLAM'ı kapat → `7` (Nav2) ile yeni haritada `2D Pose Estimate` + `Nav2 Goal` vererek otonom sürüşü başlat

## Varsayılan Dizin Beklentileri

- ROS 2 Workspace: `~/ros2_ws` (ör. `engel_kacis` paketi)
- Haritalar & Parametreler: `~/haritalar/` (`ilk_haritam.yaml`, `my_burger.yaml` veya menüden seçilecek diğer `.yaml` dosyaları)

> Haritalar ve `~/ros2_ws` mevcut değilse bile betik menü üzerinden kurulum, SLAM haritalama ve yeni harita kaydetme akışını destekler.

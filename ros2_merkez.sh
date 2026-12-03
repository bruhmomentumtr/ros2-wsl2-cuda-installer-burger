#!/usr/bin/env bash
# ==============================================================================
#  ROS 2 + GPU/CUDA + Linux / WSL2 Global Simulasyon Kontrol Merkezi
#  Dosya: ros2_merkez.sh
#  Uyumluluk: Gercek Linux (Ubuntu/Debian X11 & Wayland) + WSL2 (WSLg)
#             NVIDIA CUDA'li veya CUDA'siz (Intel/AMD/CPU-only) sistemler
#  Zorunlu:   xterm (coklu simulasyon pencereleri icin sarttir)
#  Not: Mevcut .sh dosyalarina ve ~/.bashrc yapilandirmasina dokunmadan calisir.
# ==============================================================================

# ------------------------------------------------------------------------------
# Renk ve Bicimlendirme Tanimlari
# ------------------------------------------------------------------------------
if [ -t 1 ]; then
    C_RESET='\033[0m'
    C_BOLD='\033[1m'
    C_RED='\033[0;31m'
    C_GREEN='\033[0;32m'
    C_YELLOW='\033[1;33m'
    C_BLUE='\033[0;34m'
    C_CYAN='\033[0;36m'
    C_MAGENTA='\033[0;35m'
    C_GRAY='\033[0;90m'
else
    C_RESET='' C_BOLD='' C_RED='' C_GREEN='' C_YELLOW='' C_BLUE='' C_CYAN='' C_MAGENTA='' C_GRAY=''
fi

# ------------------------------------------------------------------------------
# Varsayilan Yapilandirma & Otomatik Platform Algilama Degiskenleri
# ------------------------------------------------------------------------------
IS_WSL=0
PLATFORM_LABEL="Native Linux"
OS_PRETTY="Linux"
OS_CODENAME="jammy"
OS_VERSION_ID="22.04"
DISPLAY_SERVER="Bilinmiyor"

HAS_NVIDIA_GPU=0
HAS_NVIDIA_SMI=0
HAS_CUDA=0
GPU_SUMMARY="Tespit edilmedi (CPU / Dahili GPU)"

ROS_DISTRO_NAME="humble"
ROS_SETUP="/opt/ros/${ROS_DISTRO_NAME}/setup.bash"
GAZEBO_SETUP="/usr/share/gazebo/setup.sh"
ROS2_WS_DIR="${HOME}/ros2_ws"
MAPS_DIR="${HOME}/haritalar"

TB3_MODEL="${TURTLEBOT3_MODEL:-burger}"
GAZEBO_WORLD="turtlebot3_world.launch.py"
ACTIVE_MAP="${MAPS_DIR}/ilk_haritam.yaml"
ACTIVE_PARAMS="${MAPS_DIR}/my_burger.yaml"
RMW_IMPL="${RMW_IMPLEMENTATION:-rmw_cyclonedds_cpp}"

WAIT_GAZEBO=8
WAIT_NAV2=10

# Bu script tarafindan baslatilan arka plan PID'leri
MANAGED_PIDS=()
LAST_LAUNCHED_PID=""
GAZEBO_SOURCED=0

# ------------------------------------------------------------------------------
# Yardimci Cikti Fonksiyonlari
# ------------------------------------------------------------------------------
info()    { echo -e "${C_CYAN}[BILGI]${C_RESET} $*"; }
ok()      { echo -e "${C_GREEN}[OK]${C_RESET} $*"; }
warn()    { echo -e "${C_YELLOW}[UYARI]${C_RESET} $*"; }
err()     { echo -e "${C_RED}[HATA]${C_RESET} $*"; }
tip()     { echo -e "${C_MAGENTA}[IPUCU]${C_RESET} $*"; }
section() { echo -e "\n${C_BOLD}${C_BLUE}=== $* ===${C_RESET}"; }

pause_screen() {
    echo ""
    read -r -p "Devam etmek icin Enter'a basin..." _
}

confirm_yn() {
    local prompt="$1"
    local default="${2:-n}"
    local ans
    if [[ "$default" == "e" || "$default" == "E" ]]; then
        read -r -p "$prompt [E/h]: " ans
        ans="${ans:-E}"
    else
        read -r -p "$prompt [e/H]: " ans
        ans="${ans:-H}"
    fi
    [[ "$ans" =~ ^[EeYy]$ ]]
}

# ------------------------------------------------------------------------------
# Otomatik Platform, OS, GPU/CUDA, XTerm ve ROS 2 Algilama
# ------------------------------------------------------------------------------
has_xterm() {
    [ "${FORCE_NO_XTERM:-0}" = "1" ] && return 1
    command -v xterm >/dev/null 2>&1
}

detect_environment() {
    # 1. OS bilgisi
    if [ -f /etc/os-release ]; then
        # shellcheck disable=SC1091
        . /etc/os-release
        OS_PRETTY="${PRETTY_NAME:-Linux}"
        OS_CODENAME="${UBUNTU_CODENAME:-${VERSION_CODENAME:-jammy}}"
        OS_VERSION_ID="${VERSION_ID:-22.04}"
    fi

    # 2. WSL2 vs Gercek (Native) Linux tespiti
    IS_WSL=0
    if [ "${FORCE_PLATFORM:-}" = "wsl" ]; then
        IS_WSL=1
    elif [ "${FORCE_PLATFORM:-}" = "native" ]; then
        IS_WSL=0
    elif [ -n "${WSL_DISTRO_NAME:-}" ] || [ -n "${WSL_INTEROP:-}" ] || grep -qiE "microsoft|wsl" /proc/version 2>/dev/null; then
        IS_WSL=1
    fi

    if [ "$IS_WSL" -eq 1 ]; then
        PLATFORM_LABEL="WSL2 (${WSL_DISTRO_NAME:-$OS_CODENAME})"
    else
        PLATFORM_LABEL="Native Linux (${OS_CODENAME})"
    fi

    # 3. Ekran sunucusu tespiti
    if [ "$IS_WSL" -eq 1 ] && { [ -n "${DISPLAY:-}" ] || [ -n "${WAYLAND_DISPLAY:-}" ]; }; then
        DISPLAY_SERVER="WSLg (DISPLAY=${DISPLAY:-yok}, WAYLAND=${WAYLAND_DISPLAY:-yok})"
    elif [ -n "${WAYLAND_DISPLAY:-}" ]; then
        DISPLAY_SERVER="Wayland (WAYLAND=${WAYLAND_DISPLAY}, XWayland=${DISPLAY:-yok})"
    elif [ -n "${DISPLAY:-}" ]; then
        DISPLAY_SERVER="X11 (DISPLAY=${DISPLAY})"
    else
        DISPLAY_SERVER="Headless (DISPLAY tanimli degil)"
    fi

    # 4. ROS 2 dagitim tespiti (kurulu olan oncelikli, yoksa Ubuntu surumune gore)
    if [ -f "/opt/ros/humble/setup.bash" ]; then
        ROS_DISTRO_NAME="humble"
    elif [ -f "/opt/ros/jazzy/setup.bash" ]; then
        ROS_DISTRO_NAME="jazzy"
    elif [ -f "/opt/ros/iron/setup.bash" ]; then
        ROS_DISTRO_NAME="iron"
    elif [ -f "/opt/ros/foxy/setup.bash" ]; then
        ROS_DISTRO_NAME="foxy"
    else
        case "$OS_CODENAME" in
            noble) ROS_DISTRO_NAME="jazzy" ;;
            focal) ROS_DISTRO_NAME="foxy" ;;
            *)     ROS_DISTRO_NAME="humble" ;;
        esac
    fi
    ROS_SETUP="/opt/ros/${ROS_DISTRO_NAME}/setup.bash"

    # 5. GPU & CUDA tespiti (CUDA zorunlu degildir!)
    HAS_NVIDIA_GPU=0
    HAS_NVIDIA_SMI=0
    HAS_CUDA=0
    GPU_SUMMARY="CPU / Dahili GPU (CUDA yok)"

    if [ "${FORCE_NO_CUDA:-0}" != "1" ]; then
        if command -v nvidia-smi >/dev/null 2>&1; then
            local smi_out
            smi_out="$(nvidia-smi --query-gpu=name --format=csv,noheader 2>/dev/null | head -n 1)"
            if [ -n "$smi_out" ]; then
                HAS_NVIDIA_GPU=1
                HAS_NVIDIA_SMI=1
                GPU_SUMMARY="$smi_out"
            fi
        fi

        # Gercek Linux'ta nvidia-smi yoksa ama PCI'da NVIDIA kart varsa tespit et
        if [ "$HAS_NVIDIA_GPU" -eq 0 ] && [ "$IS_WSL" -eq 0 ] && command -v lspci >/dev/null 2>&1; then
            local pci_nv
            pci_nv="$(lspci 2>/dev/null | grep -iE 'vga|3d|display' | grep -i nvidia | head -n 1)"
            if [ -n "$pci_nv" ]; then
                HAS_NVIDIA_GPU=1
                GPU_SUMMARY="NVIDIA (surucu kurulu degil)"
            fi
        fi

        if command -v nvcc >/dev/null 2>&1 || [ -x "/usr/local/cuda/bin/nvcc" ]; then
            HAS_CUDA=1
        fi
    fi

    # NVIDIA yoksa Native Linux'ta dahili GPU (Intel/AMD/VM) adini yakala
    if [ "$HAS_NVIDIA_GPU" -eq 0 ] && [ "$IS_WSL" -eq 0 ] && command -v lspci >/dev/null 2>&1; then
        local pci_gpu
        pci_gpu="$(lspci 2>/dev/null | grep -iE 'vga|3d|display' | head -n 1 | sed 's/^.*: //')"
        if [ -n "$pci_gpu" ]; then
            GPU_SUMMARY="${pci_gpu} (CUDA yok)"
        fi
    fi

    # GPU etiketini kisalt
    if [ "$HAS_NVIDIA_GPU" -eq 1 ] && [ "$HAS_CUDA" -eq 1 ]; then
        GPU_SHORT="NVIDIA+CUDA"
    elif [ "$HAS_NVIDIA_GPU" -eq 1 ]; then
        GPU_SHORT="NVIDIA (CUDA yok)"
    else
        GPU_SHORT="CPU/Mesa (CUDA yok)"
    fi
}

# ------------------------------------------------------------------------------
# Ortam Hazirlama (Platforma Duyarli: Native Linux & WSL2, CUDA Opsiyonel)
# ------------------------------------------------------------------------------
append_path_unique() {
    local var_name="$1"
    local new_dir="$2"
    [ -d "$new_dir" ] || return 0
    local current_val="${!var_name:-}"
    case ":${current_val}:" in
        *":${new_dir}:"*) ;;
        *)
            if [ -z "$current_val" ]; then
                export "${var_name}=${new_dir}"
            else
                export "${var_name}=${new_dir}:${current_val}"
            fi
            ;;
    esac
}

prepare_env() {
    detect_environment

    # CUDA yalnizca mevcutsa (ve FORCE_NO_CUDA=1 degilse) eklenir
    if [ "${FORCE_NO_CUDA:-0}" != "1" ]; then
        append_path_unique PATH "/usr/local/cuda/bin"
        append_path_unique LD_LIBRARY_PATH "/usr/local/cuda/lib64"
    fi

    # WSL2'ye ozel kutuphane ve D3D12 GPU ayarlari (Native Linux'ta eklenmez!)
    if [ "$IS_WSL" -eq 1 ]; then
        append_path_unique LD_LIBRARY_PATH "/usr/lib/wsl/lib"
        if [ "$HAS_NVIDIA_GPU" -eq 1 ]; then
            export MESA_D3D12_DEFAULT_ADAPTER_NAME="NVIDIA"
        else
            unset MESA_D3D12_DEFAULT_ADAPTER_NAME 2>/dev/null || true
        fi
        export QT_QPA_PLATFORM="xcb"
        export GDK_BACKEND="x11"
    else
        # Gercek Linux'ta WSL'e ozel degiskenleri temizle
        unset MESA_D3D12_DEFAULT_ADAPTER_NAME 2>/dev/null || true
        # Gercek Linux Wayland oturumunda Gazebo/RViz2/Qt uyumlulugu icin XWayland (xcb)
        if [ -n "${WAYLAND_DISPLAY:-}" ]; then
            export QT_QPA_PLATFORM="xcb"
            export GDK_BACKEND="x11"
        fi
    fi

    # ROS 2
    if [ -f "$ROS_SETUP" ]; then
        # shellcheck disable=SC1090
        source "$ROS_SETUP"
    fi

    # Gazebo Classic (tekrarli LD_LIBRARY_PATH sismesini onlemek icin bir kez source edilir)
    if [ "$GAZEBO_SOURCED" -eq 0 ] && [ -f "$GAZEBO_SETUP" ]; then
        # shellcheck disable=SC1090
        source "$GAZEBO_SETUP"
        GAZEBO_SOURCED=1
    fi

    # Kullanici Workspace'i (ros2_ws)
    if [ -f "${ROS2_WS_DIR}/install/setup.bash" ]; then
        # shellcheck disable=SC1090
        source "${ROS2_WS_DIR}/install/setup.bash"
    fi

    export TURTLEBOT3_MODEL="$TB3_MODEL"
    export RMW_IMPLEMENTATION="$RMW_IMPL"

    local tb3_models="/opt/ros/${ROS_DISTRO_NAME}/share/turtlebot3_gazebo/models"
    if [ -d "$tb3_models" ]; then
        case ":${GAZEBO_MODEL_PATH:-}:" in
            *":${tb3_models}:"*) ;;
            *) export GAZEBO_MODEL_PATH="${GAZEBO_MODEL_PATH:+${GAZEBO_MODEL_PATH}:}${tb3_models}" ;;
        esac
    fi
}

# Alt xterm pencereleri icin platforma uygun ortam hazirlama komutu uretir
build_env_cmd() {
    local lines=""
    if [ "${FORCE_NO_CUDA:-0}" != "1" ] && [ -d "/usr/local/cuda/bin" ]; then
        lines+="export PATH=\"/usr/local/cuda/bin:\$PATH\"; "
    fi
    if [ "${FORCE_NO_CUDA:-0}" != "1" ] && [ -d "/usr/local/cuda/lib64" ]; then
        lines+="export LD_LIBRARY_PATH=\"/usr/local/cuda/lib64:\${LD_LIBRARY_PATH:-}\"; "
    fi
    if [ "$IS_WSL" -eq 1 ]; then
        [ -d "/usr/lib/wsl/lib" ] && lines+="export LD_LIBRARY_PATH=\"/usr/lib/wsl/lib:\${LD_LIBRARY_PATH:-}\"; "
        [ "$HAS_NVIDIA_GPU" -eq 1 ] && lines+="export MESA_D3D12_DEFAULT_ADAPTER_NAME=\"NVIDIA\"; "
        lines+="export QT_QPA_PLATFORM=\"xcb\"; export GDK_BACKEND=\"x11\"; "
    else
        lines+="unset MESA_D3D12_DEFAULT_ADAPTER_NAME 2>/dev/null || true; "
        [ -n "${WAYLAND_DISPLAY:-}" ] && lines+="export QT_QPA_PLATFORM=\"xcb\"; export GDK_BACKEND=\"x11\"; "
    fi

    cat <<EOF
${lines}
[ -f "${ROS_SETUP}" ] && source "${ROS_SETUP}"
[ -f "${GAZEBO_SETUP}" ] && source "${GAZEBO_SETUP}"
[ -f "${ROS2_WS_DIR}/install/setup.bash" ] && source "${ROS2_WS_DIR}/install/setup.bash"
export TURTLEBOT3_MODEL="${TB3_MODEL}"
export RMW_IMPLEMENTATION="${RMW_IMPL}"
export GAZEBO_MODEL_PATH="\${GAZEBO_MODEL_PATH:+\${GAZEBO_MODEL_PATH}:}/opt/ros/${ROS_DISTRO_NAME}/share/turtlebot3_gazebo/models"
EOF
}

# ZORUNLU XTerm kontrolu (kurulu degilse aninda kurulum ister, kurulmazsa bloke eder)
ensure_xterm_required() {
    if has_xterm; then
        return 0
    fi

    echo ""
    err "ZORUNLU BILESEN EKSIK: 'xterm' kurulu degil!"
    tip "Bu kontrol merkezinde Gazebo, RViz2, SLAM, Nav2 ve kontrol araclari ayri 'xterm' pencerelerinde calisir."
    tip "'xterm' kurulmadan simulasyon senaryolari ve moduler pencere baslatici calistirilamaz."
    echo ""

    if ! command -v apt-get >/dev/null 2>&1; then
        err "apt-get bulunamadi. Lutfen dagitiminizin paket yoneticisi ile 'xterm' paketini manuel kurun."
        return 1
    fi

    if confirm_yn "Zorunlu 'xterm' paketini simdi kurmak ister misiniz? (sudo apt install -y xterm)" "e"; then
        sudo apt update && sudo apt install -y xterm
        if has_xterm; then
            ok "'xterm' basariyla kuruldu!"
            return 0
        else
            err "'xterm' kurulumu tamamlanamadi!"
            return 1
        fi
    else
        err "'xterm' zorunludur; kurulum reddedildigi icin bu islem iptal edildi."
        return 1
    fi
}

# xterm (ZORUNLU) ve DISPLAY/Wayland on kontrolu
check_gui_ready() {
    ensure_xterm_required || return 1

    if [ -z "${DISPLAY:-}" ] && [ -z "${WAYLAND_DISPLAY:-}" ]; then
        err "Grafik ortami (DISPLAY / WAYLAND_DISPLAY) bulunamadi!"
        if [ "$IS_WSL" -eq 1 ]; then
            tip "WSL2'de WSLg acik olmalidir. Windows PowerShell'de 'wsl --update' yapip WSL'i yeniden baslatin."
        else
            tip "Gercek Linux'ta masaustu oturumu icinden calistirin veya SSH kullaniyorsaniz 'ssh -X' / 'export DISPLAY=:0' ayarlayin."
        fi
        return 1
    fi
    return 0
}

# Yeni bir xterm penceresinde komut baslatir ve PID'i global degiskenlere kaydeder
launch_in_xterm() {
    local title="$1"
    local geometry="$2"
    local cmd="$3"
    local env_block
    env_block="$(build_env_cmd)"

    xterm -fa 'Monospace' -fs 11 -T "$title" -geometry "$geometry" \
        -e bash -c "${env_block}; echo '--- ${title} ---'; ${cmd}; echo ''; echo '[Islem sonlandi. Pencere acik birakildi.]'; exec bash" \
        >/dev/null 2>&1 &
    LAST_LAUNCHED_PID=$!
    MANAGED_PIDS+=("$LAST_LAUNCHED_PID")
}

# Onceki Gazebo sureclerini temizle
cleanup_gazebo() {
    if pgrep -x gzserver >/dev/null 2>&1 || pgrep -x gzclient >/dev/null 2>&1; then
        info "Onceki Gazebo surecleri (gzserver/gzclient) temizleniyor..."
        pkill -9 gzserver gzclient 2>/dev/null || true
        sleep 1
    fi
}

# Belirli PID listesini ve Gazebo'yu temizce kapat
stop_scenario_pids() {
    local pids=("$@")
    info "Senaryo surecleri durduruluyor..."
    for p in "${pids[@]}"; do
        if kill -0 "$p" 2>/dev/null; then
            pkill -P "$p" 2>/dev/null || true
            kill "$p" 2>/dev/null || true
        fi
    done
    pkill -9 gzserver gzclient 2>/dev/null || true
    ok "Senaryo kapatildi."
}

# Aktif SLAM /map topic'ini ~/haritalar/ altina kaydeder
save_current_map() {
    prepare_env
    mkdir -p "$MAPS_DIR"
    local world_slug="${GAZEBO_WORLD%.launch.py}"
    local default_name="harita_${world_slug}_$(date +%Y%m%d_%H%M%S)"

    echo ""
    section "Harita Kaydetme (map_saver_cli)"
    tip "Eski haritalarinizi ezmemek icin farkli bir isim verin (varsayilan isim otomatik benzersiz uretilir)."
    tip "Kaydetmeden once RViz2'de siyah duvarlarin ve gri bos alanlarin netlestiginden emin olun."
    echo "  Mevcut kayitli haritalar: $(ls -1 "${MAPS_DIR}"/*.yaml 2>/dev/null | xargs -n1 basename 2>/dev/null | tr '\n' ' ' || echo '(yok)')"
    echo ""
    read -r -p "Kaydedilecek harita adi [${default_name}]: " map_name
    map_name="${map_name:-$default_name}"
    local target_path="${MAPS_DIR}/${map_name}"

    info "Harita kaydediliyor: ${target_path}.yaml ve ${target_path}.pgm ..."
    if ros2 run nav2_map_server map_saver_cli -f "$target_path"; then
        ok "Harita basariyla kaydedildi: ${target_path}.yaml"
        if confirm_yn "Bu yeni haritayi [7] Nav2 icin aktif harita olarak secmek ister misiniz?" "e"; then
            ACTIVE_MAP="${target_path}.yaml"
            ok "Aktif Nav2 haritasi guncellendi: $ACTIVE_MAP"
            tip "Simdi 'k' ile SLAM'i kapatip ana menuden [7] Nav2 ile bu haritada otonom navigasyon baslatabilirsiniz!"
        fi
    else
        err "Harita kaydedilemedi! SLAM dugumunun (/map topic'inin) aktif oldugundan emin olun."
        tip "Gazebo ve SLAM yeni acildiysa 5-10 sn bekleyip tekrar 's' ile deneyebilirsiniz."
    fi
}

# Senaryo acildiktan sonra kullaniciya kontrol ver (dur / menuye don / SLAM'da harita kaydet)
scenario_control_prompt() {
    local scenario_name="$1"
    local mode="$2"
    shift 2
    local pids=("$@")

    echo ""
    echo -e "${C_GREEN}${C_BOLD}${scenario_name} baslatildi!${C_RESET}"
    if [ "$mode" == "slam" ]; then
        echo -e "  ${C_GREEN}${C_BOLD}[s]${C_RESET}             -> HARITAYI SIMDI KAYDET (~/haritalar/ altina - SLAM kapanmaz)"
    fi
    echo -e "  ${C_YELLOW}[k]${C_RESET} veya ${C_YELLOW}Ctrl+C${C_RESET} -> Bu senaryoyu kapat ve ana menuye don"
    echo -e "  ${C_CYAN}[m]${C_RESET}             -> Surecleri ACIK BIRAK ve ana menuye don (ek modul acmak icin)"
    echo ""

    local cancelled=0
    trap 'cancelled=1' SIGINT

    local prompt_label="[k/m]"
    [ "$mode" == "slam" ] && prompt_label="[s/k/m]"

    local choice=""
    while true; do
        if [ "$cancelled" -eq 1 ]; then
            echo ""
            stop_scenario_pids "${pids[@]}"
            break
        fi
        read -r -p "Seciminiz ${prompt_label}: " choice || {
            echo ""
            stop_scenario_pids "${pids[@]}"
            break
        }
        case "$choice" in
            s|S)
                if [ "$mode" == "slam" ]; then
                    trap - SIGINT
                    save_current_map
                    trap 'cancelled=1' SIGINT
                    echo ""
                    tip "SLAM hala acik! Taramaya devam edip tekrar [s] ile kaydedebilir veya [k] ile kapatabilirsiniz."
                else
                    warn "Harita kaydetme kisayolu [s] sadece SLAM senaryosunda aktiftir."
                fi
                ;;
            k|K)
                stop_scenario_pids "${pids[@]}"
                break
                ;;
            m|M)
                info "Surecler arka planda calismaya devam ediyor. Ana menuye donuluyor..."
                tip "Acik surecleri daha sonra [11] Surec Yonetimi menusuyle kapatabilirsiniz."
                break
                ;;
            *)
                if [ "$mode" == "slam" ]; then
                    warn "Lutfen 's' (harita kaydet), 'k' (kapat) veya 'm' (acik birakip menuye don) girin."
                else
                    warn "Lutfen 'k' (kapat) veya 'm' (acik birakip menuye don) girin."
                fi
                ;;
        esac
    done

    trap - SIGINT
}

# Paket kontrol yardimcisi
check_and_install_pkgs() {
    local group_name="$1"
    shift
    local pkgs=("$@")
    local missing=()

    for pkg in "${pkgs[@]}"; do
        if ! dpkg -s "$pkg" >/dev/null 2>&1; then
            missing+=("$pkg")
        fi
    done

    if [ ${#missing[@]} -eq 0 ]; then
        ok "${group_name}: Tum paketler zaten kurulu (${#pkgs[@]} paket)."
        return 0
    fi

    warn "${group_name} icin eksik paketler (${#missing[@]} adet):"
    for m in "${missing[@]}"; do
        echo "   - $m"
    done

    if confirm_yn "Bu eksik paketleri apt ile kurmak ister misiniz?" "e"; then
        sudo apt update && sudo apt install -y "${missing[@]}"
        if [ $? -eq 0 ]; then
            ok "${group_name} paketleri basariyla kuruldu."
        else
            err "${group_name} paket kurulumunda hata olustu!"
            return 1
        fi
    else
        info "Kurulum atlandi."
    fi
}

# ==============================================================================
# [1] SISTEM, PLATFORM, XTERM, GPU/CUDA & ROS 2 SAGLIK KONTROLU
# ==============================================================================
action_health_check() {
    prepare_env
    section "1. Sistem, Platform & Ekran Bilgileri"
    echo "  OS              : ${OS_PRETTY} (codename: ${OS_CODENAME})"
    echo "  Platform        : ${PLATFORM_LABEL}"
    echo "  Ekran Sunucusu  : ${DISPLAY_SERVER}"
    if has_xterm; then
        ok "XTerm (Zorunlu) : Kurulu ($(command -v xterm))"
    else
        err "XTerm (Zorunlu) : EKSIK! Simulasyon pencereleri icin 'xterm' kurulmasi ZORUNLUDUR."
    fi

    section "2. GPU, Grafik & CUDA Durumu (CUDA Opsiyoneldir)"
    if [ "$HAS_NVIDIA_SMI" -eq 1 ]; then
        local gpu_info
        gpu_info="$(nvidia-smi --query-gpu=name,driver_version,memory.total --format=csv,noheader 2>/dev/null | head -n 1)"
        ok "NVIDIA GPU      : $gpu_info"
    elif [ "$HAS_NVIDIA_GPU" -eq 1 ]; then
        warn "NVIDIA GPU      : Donanim tespit edildi ancak nvidia-smi calismiyor (Linux NVIDIA surucusu eksik olabilir)."
    else
        info "GPU Modu        : ${GPU_SUMMARY} (CUDA zorunlu degil; Gazebo/ROS 2 CPU veya dahili GPU ile calisir)"
    fi

    if [ "$HAS_CUDA" -eq 1 ] && command -v nvcc >/dev/null 2>&1; then
        local nvcc_ver
        nvcc_ver="$(nvcc --version | grep -E 'release' | sed 's/^.*release /CUDA /')"
        ok "CUDA Toolkit    : $nvcc_ver ($(command -v nvcc))"
    elif [ "$HAS_NVIDIA_GPU" -eq 1 ]; then
        warn "CUDA Toolkit    : Kurulu degil (NVIDIA kartiniz var; isterseniz [2] menusu ile kurabilirsiniz)."
    else
        info "CUDA Toolkit    : Kurulu degil / gerekmiyor (CUDA olmayan sistem modu aktif)."
    fi

    if command -v glxinfo >/dev/null 2>&1; then
        local renderer
        renderer="$(glxinfo -B 2>/dev/null | grep -E 'OpenGL renderer' | cut -d: -f2- | xargs)"
        if [ -n "$renderer" ]; then
            if echo "$renderer" | grep -qi "llvmpipe"; then
                warn "OpenGL Renderer : $renderer (Yazilim/CPU render - calisir ama agir dunyalarda yavas olabilir)"
            else
                ok "OpenGL Renderer : $renderer"
            fi
        fi
    else
        info "OpenGL Testi    : glxinfo yok (isterseniz [2 -> 3] ile mesa-utils kurup test edebilirsiniz)"
    fi

    section "3. ROS 2 (${ROS_DISTRO_NAME}) & Paket Durumu"
    if [ -f "$ROS_SETUP" ]; then
        ok "ROS 2 Setup     : $ROS_SETUP (Distro: ${ROS_DISTRO:-$ROS_DISTRO_NAME})"
    else
        err "ROS 2 (${ROS_DISTRO_NAME}) kurulu degil ($ROS_SETUP yok)."
    fi
    echo "  RMW             : ${RMW_IMPLEMENTATION}"
    echo "  TB3 Model       : ${TURTLEBOT3_MODEL}"

    local check_list=(
        "xterm"
        "ros-${ROS_DISTRO_NAME}-desktop"
        "ros-${ROS_DISTRO_NAME}-rmw-cyclonedds-cpp"
        "ros-${ROS_DISTRO_NAME}-turtlebot3-simulations"
        "ros-${ROS_DISTRO_NAME}-cartographer-ros"
        "ros-${ROS_DISTRO_NAME}-slam-toolbox"
        "ros-${ROS_DISTRO_NAME}-navigation2"
        "ros-${ROS_DISTRO_NAME}-turtlebot3-navigation2"
        "ros-${ROS_DISTRO_NAME}-rqt-robot-steering"
        "ros-${ROS_DISTRO_NAME}-teleop-twist-keyboard"
        "ros-${ROS_DISTRO_NAME}-ros-gz-sim"
    )
    if [ "$ROS_DISTRO_NAME" = "humble" ] || [ "$ROS_DISTRO_NAME" = "foxy" ]; then
        check_list+=("ros-${ROS_DISTRO_NAME}-gazebo-ros-pkgs")
    fi

    for p in "${check_list[@]}"; do
        if dpkg -s "$p" >/dev/null 2>&1; then
            echo -e "  ${C_GREEN}[+]${C_RESET} $p"
        else
            echo -e "  ${C_RED}[-]${C_RESET} $p (eksik)"
        fi
    done

    section "4. Workspace, Haritalar & Mevcut Scriptler"
    if [ -d "${ROS2_WS_DIR}/src" ]; then
        ok "Workspace       : ${ROS2_WS_DIR}"
        echo "  src paketleri   : $(ls -1 "${ROS2_WS_DIR}/src" 2>/dev/null | tr '\n' ' ' || echo '(bos)')"
        if [ -f "${ROS2_WS_DIR}/install/setup.bash" ]; then
            ok "Derleme durumu  : install/setup.bash mevcut"
        else
            warn "Derleme durumu  : install/setup.bash yok (colcon build gerekli)"
        fi
    else
        info "Workspace       : Henuz olusturulmamis (${ROS2_WS_DIR} - [4] menusunden olusturabilirsiniz)"
    fi

    if [ -d "$MAPS_DIR" ]; then
        ok "Harita klasoru  : $MAPS_DIR"
        ls -1 "$MAPS_DIR" | sed 's/^/   - /'
    else
        info "Harita klasoru  : Henuz yok (${MAPS_DIR} - ilk SLAM harita kaydinda otomatik olusturulur)"
    fi

    local found_legacy=0
    for f in sim_baslat.sh slam_baslat.sh nav2_baslat.sh devriye_baslat.sh; do
        if [ -f "${HOME}/${f}" ]; then
            [ "$found_legacy" -eq 0 ] && echo "  Mevcut .sh dosyalari (dokunulmadan korunuyor):"
            echo "   - ~/${f}"
            found_legacy=1
        fi
    done

    echo ""
    if ! has_xterm; then
        err "ONCELIKLI ADIM: 'xterm' zorunludur! [3 -> 0] ile hemen kurun."
    fi
    tip "Eksik paketler icin [3], GPU/OpenGL/XTerm testi icin [2], ~/ros2_ws icin [4] menulerini kullanin."
    tip "CUDA olmasa bile [5] Temel Simulasyon, [6] SLAM ve [7] Nav2 sorunsuz calisir."
}

# ==============================================================================
# [2] GPU, CUDA & GRAFIK / XTERM HAZIRLAMA VE TEST
# ==============================================================================
action_cuda_setup() {
    while true; do
        prepare_env
        clear
        section "GPU, CUDA & Grafik / XTerm Hazirlama Menusu"
        echo -e "  ${C_GRAY}Algilanan: Platform=${PLATFORM_LABEL} | GPU=${GPU_SHORT} | XTerm=$(has_xterm && echo 'OK' || echo 'EKSIK!')${C_RESET}"
        if [ "$IS_WSL" -eq 1 ]; then
            tip "WSL2 Modu: NVIDIA surucusu Windows'tan gelir; WSL icine sadece 'cuda-toolkit' kurulur (linux-nvidia-driver kurmayin)."
        else
            tip "Gercek Linux Modu: WSL/D3D12 degiskenleri kullanilmaz. Intel/AMD/NVIDIA veya CPU/Mesa ile dogrudan calisir."
        fi
        tip "CUDA opsiyoneldir; ancak 'xterm' pencereleri ZORUNLUDUR. [3] ile OpenGL ve XTerm pencere testi yapabilirsiniz."
        echo ""
        echo "  1) GPU, Surucu & CUDA Durumunu Goster (NVIDIA / Intel / AMD / CPU)"
        echo "  2) CUDA Toolkit Kurulumu (Sadece NVIDIA GPU varsa - WSL2 & Gercek Linux uyumlu)"
        echo "  3) Grafik (OpenGL) & Zorunlu XTerm Pencere Testi"
        echo "  4) Aktif Platform Ortam Degiskenlerini Yazdir"
        echo "  0) Ana menuye don"
        echo ""
        read -r -p "Seciminiz: " sub

        case "$sub" in
            1)
                prepare_env
                echo ""
                echo "Platform : ${PLATFORM_LABEL}"
                echo "Ekran    : ${DISPLAY_SERVER}"
                echo ""
                if [ "$HAS_NVIDIA_SMI" -eq 1 ]; then
                    nvidia-smi
                else
                    info "nvidia-smi aktif degil (NVIDIA surucusu yok veya CUDA'siz sistem)."
                    if command -v lspci >/dev/null 2>&1; then
                        echo "PCI Ekran Karti Bilgisi:"
                        lspci | grep -iE 'vga|3d|display' | sed 's/^/  /' || echo "  (PCI GPU bulunamadi)"
                    fi
                fi
                echo ""
                if [ "$HAS_CUDA" -eq 1 ] && command -v nvcc >/dev/null 2>&1; then
                    nvcc --version
                    ls -ld /usr/local/cuda* 2>/dev/null || true
                else
                    info "CUDA (nvcc) kurulu degil. ROS 2, Gazebo, SLAM ve Nav2 CUDA olmadan da calisir."
                fi
                pause_screen
                ;;
            2)
                prepare_env
                echo ""
                if [ "$HAS_NVIDIA_GPU" -eq 0 ]; then
                    warn "Bu sistemde NVIDIA GPU tespit edilmedi (${GPU_SUMMARY})."
                    tip "CUDA sadece NVIDIA ekran kartlarinda calisir. Intel, AMD veya sadece CPU sistemlerde kurmaniza gerek yoktur."
                    if ! confirm_yn "Yine de manuel olarak devam etmek ister misiniz?" "n"; then
                        pause_screen
                        continue
                    fi
                fi

                if [ "$IS_WSL" -eq 0 ] && [ "$HAS_NVIDIA_SMI" -eq 0 ] && [ "$HAS_NVIDIA_GPU" -eq 1 ]; then
                    warn "Gercek Linux'ta NVIDIA kart bulundu ancak surucu (nvidia-smi) aktif degil!"
                    tip "Once NVIDIA Linux surucusunu kurup bilgisayari yeniden baslatmaniz onerilir:"
                    echo "   sudo apt update && sudo apt install -y ubuntu-drivers-common && sudo ubuntu-drivers autoinstall"
                    echo ""
                fi

                if [ "$HAS_CUDA" -eq 1 ] && command -v nvcc >/dev/null 2>&1; then
                    ok "CUDA Toolkit zaten kurulu: $(nvcc --version | grep release)"
                    if ! confirm_yn "Yine de CUDA deposu/paket guncellemesini kontrol etmek ister misiniz?" "n"; then
                        pause_screen
                        continue
                    fi
                fi

                local cuda_repo_slug="wsl-ubuntu"
                if [ "$IS_WSL" -eq 0 ]; then
                    case "$OS_CODENAME" in
                        noble) cuda_repo_slug="ubuntu2404" ;;
                        *)     cuda_repo_slug="ubuntu2204" ;;
                    esac
                fi
                local cuda_keyring_url="https://developer.download.nvidia.com/compute/cuda/repos/${cuda_repo_slug}/x86_64/cuda-keyring_1.1-1_all.deb"

                info "Secilen CUDA deposu (${PLATFORM_LABEL}): ${cuda_repo_slug}"
                echo "  URL: ${cuda_keyring_url}"
                if confirm_yn "CUDA apt keyring kontrolu ve 'cuda-toolkit' kurulumunu baslatmak ister misiniz?" "n"; then
                    if ! dpkg -s cuda-keyring >/dev/null 2>&1; then
                        if [ "$IS_WSL" -eq 1 ] && [ -f "${HOME}/cuda-keyring_1.1-1_all.deb" ]; then
                            sudo dpkg -i "${HOME}/cuda-keyring_1.1-1_all.deb"
                        else
                            curl -fsSL "$cuda_keyring_url" -o /tmp/cuda-keyring_1.1-1_all.deb \
                                && sudo dpkg -i /tmp/cuda-keyring_1.1-1_all.deb
                        fi
                    else
                        ok "cuda-keyring zaten kurulu."
                    fi
                    sudo apt update && sudo apt install -y cuda-toolkit
                    prepare_env
                    command -v nvcc >/dev/null 2>&1 && ok "CUDA hazir: $(nvcc --version | grep release)"
                fi
                pause_screen
                ;;
            3)
                prepare_env
                echo ""
                section "A) OpenGL / Grafik Testi"
                if ! command -v glxinfo >/dev/null 2>&1; then
                    warn "glxinfo (mesa-utils) kurulu degil."
                    if confirm_yn "mesa-utils paketini kurup OpenGL testi yapmak ister misiniz?" "e"; then
                        sudo apt update && sudo apt install -y mesa-utils
                    fi
                fi
                if command -v glxinfo >/dev/null 2>&1; then
                    local gl_out
                    gl_out="$(glxinfo -B 2>/dev/null | grep -E 'OpenGL vendor|OpenGL renderer|OpenGL version|direct rendering')"
                    if [ -n "$gl_out" ]; then
                        echo "$gl_out"
                        if echo "$gl_out" | grep -qi "llvmpipe"; then
                            tip "Yazilim render (llvmpipe) kullaniliyor: Gazebo acilir ama buyuk haritalarda FPS dusuk olabilir."
                        else
                            ok "Donanim hizlandirmali OpenGL aktif!"
                        fi
                    else
                        warn "glxinfo cikti uretemedi (DISPLAY/X11 baglantisini kontrol edin)."
                    fi
                fi

                echo ""
                section "B) Zorunlu XTerm Pencere Testi"
                if check_gui_ready; then
                    if confirm_yn "2 saniyelik bir test 'xterm' penceresi acip X11/WSLg goruntusunu dogrulamak ister misiniz?" "e"; then
                        if xterm -fa 'Monospace' -fs 11 -T "XTerm Test" -geometry 60x10+100+100 \
                            -e bash -c "echo 'XTerm ve grafik ortami basariyla calisiyor!'; echo 'Platform: ${PLATFORM_LABEL}'; sleep 2" >/dev/null 2>&1; then
                            ok "XTerm pencere testi BASARILI!"
                        else
                            err "XTerm penceresi acilamadi! DISPLAY=${DISPLAY:-<bos>} ayarini kontrol edin."
                        fi
                    fi
                fi
                pause_screen
                ;;
            4)
                prepare_env
                echo ""
                info "Aktif ortam degiskenleri (${PLATFORM_LABEL} - mevcut .bashrc degistirilmez):"
                echo "  PLATFORM                        : ${PLATFORM_LABEL}"
                echo "  GPU / CUDA                      : ${GPU_SUMMARY} (HAS_CUDA=${HAS_CUDA})"
                echo "  ROS_DISTRO                      : ${ROS_DISTRO_NAME}"
                echo "  DISPLAY / WAYLAND               : ${DISPLAY:-<bos>} / ${WAYLAND_DISPLAY:-<bos>}"
                echo "  PATH (CUDA)                     : $(echo "$PATH" | tr ':' '\n' | grep cuda | head -n 1 || echo '<yok - CUDA pasif>')"
                echo "  LD_LIBRARY_PATH                 : ${LD_LIBRARY_PATH:-<bos>}"
                echo "  MESA_D3D12_DEFAULT_ADAPTER_NAME : ${MESA_D3D12_DEFAULT_ADAPTER_NAME:-<tanimsiz - Native/Non-NVIDIA>}"
                echo "  QT_QPA_PLATFORM                 : ${QT_QPA_PLATFORM:-<sistem varsayilani>}"
                echo "  GDK_BACKEND                     : ${GDK_BACKEND:-<sistem varsayilani>}"
                echo "  RMW_IMPLEMENTATION              : ${RMW_IMPLEMENTATION}"
                echo "  TURTLEBOT3_MODEL                : ${TURTLEBOT3_MODEL}"
                pause_screen
                ;;
            0) return 0 ;;
            *) warn "Gecersiz secim."; sleep 1 ;;
        esac
    done
}

# ==============================================================================
# [3] ROS 2 & SIMULASYON PAKETLERI KURULUMU (GLOBAL: LINUX + WSL2 + ZORUNLU XTERM)
# ==============================================================================
action_ros2_install() {
    while true; do
        prepare_env
        clear
        section "ROS 2 (${ROS_DISTRO_NAME}) & Paket Kurulum Menusu (${PLATFORM_LABEL})"
        tip "ZORUNLU: 'xterm' olmadan simulasyon pencereleri acilmaz. Eksikse once [0] ile kurun."
        tip "Ilk kurulum sirasi: [0] XTerm -> [1] ROS 2 (${ROS_DISTRO_NAME}) Temel -> [2-5] veya hepsi icin [6]."
        tip "CUDA gerekmez: Bu paketlerin tamami gercek Linux (CPU/Intel/AMD/NVIDIA) ve WSL2'de ayni sekilde calisir."
        echo ""
        echo -e "  0) ${C_YELLOW}[ZORUNLU]${C_RESET} XTerm Kurulumu / Kontrolu (Durum: $(has_xterm && echo 'Kurulu' || echo 'EKSIK!'))"
        echo "  1) ROS 2 (${ROS_DISTRO_NAME}) Temel Kurulum (depo + ros-${ROS_DISTRO_NAME}-desktop + ros-dev-tools)"
        echo "  2) Temel Gazebo + TurtleBot3 + RQt + Teleop + XTerm Paketleri"
        echo "  3) SLAM Paketleri (Cartographer + SLAM Toolbox)"
        echo "  4) Nav2 Navigasyon Paketleri (navigation2 + nav2-bringup + turtlebot3-navigation2)"
        echo "  5) Gazebo Ignition / Gz Sim Koprusu (ros-${ROS_DISTRO_NAME}-ros-gz*)"
        echo "  6) TUM gruplari (XTerm dahil) sirayla kontrol et ve eksikleri kur"
        echo "  7) Eksik klasorleri hazirla (~/ros2_ws/src ve ~/haritalar)"
        echo "  00 / q) Ana menuye don"
        echo ""
        read -r -p "Seciminiz [0-7, q=geri]: " sub

        local BASE_PKGS=(
            "xterm"
            "mesa-utils"
            "ros-${ROS_DISTRO_NAME}-rmw-cyclonedds-cpp"
            "ros-${ROS_DISTRO_NAME}-turtlebot3"
            "ros-${ROS_DISTRO_NAME}-turtlebot3-msgs"
            "ros-${ROS_DISTRO_NAME}-turtlebot3-simulations"
            "ros-${ROS_DISTRO_NAME}-rqt-robot-steering"
            "ros-${ROS_DISTRO_NAME}-teleop-twist-keyboard"
        )
        if [ "$ROS_DISTRO_NAME" = "humble" ] || [ "$ROS_DISTRO_NAME" = "foxy" ]; then
            BASE_PKGS+=("ros-${ROS_DISTRO_NAME}-gazebo-ros-pkgs")
        fi

        local SLAM_PKGS=(
            "ros-${ROS_DISTRO_NAME}-cartographer"
            "ros-${ROS_DISTRO_NAME}-cartographer-ros"
            "ros-${ROS_DISTRO_NAME}-turtlebot3-cartographer"
            "ros-${ROS_DISTRO_NAME}-slam-toolbox"
        )
        local NAV2_PKGS=(
            "ros-${ROS_DISTRO_NAME}-navigation2"
            "ros-${ROS_DISTRO_NAME}-nav2-bringup"
            "ros-${ROS_DISTRO_NAME}-turtlebot3-navigation2"
            "ros-${ROS_DISTRO_NAME}-nav2-simple-commander"
        )
        local GZ_PKGS=(
            "ros-${ROS_DISTRO_NAME}-ros-gz"
            "ros-${ROS_DISTRO_NAME}-ros-gz-sim"
            "ros-${ROS_DISTRO_NAME}-ros-gz-bridge"
        )

        case "$sub" in
            0)
                if has_xterm; then
                    ok "Zorunlu 'xterm' zaten kurulu ($(command -v xterm))."
                else
                    ensure_xterm_required || true
                fi
                pause_screen
                ;;
            1)
                if [ -f "$ROS_SETUP" ]; then
                    ok "ROS 2 (${ROS_DISTRO_NAME}) zaten kurulu ($ROS_SETUP)."
                else
                    warn "ROS 2 (${ROS_DISTRO_NAME}) bulunamadi."
                    if confirm_yn "ROS 2 (${ROS_DISTRO_NAME}) deposunu ekleyip ros-${ROS_DISTRO_NAME}-desktop ve xterm kurmak ister misiniz?" "e"; then
                        sudo apt update
                        sudo apt install -y locales software-properties-common curl xterm
                        sudo locale-gen en_US en_US.UTF-8
                        sudo update-locale LC_ALL=en_US.UTF-8 LANG=en_US.UTF-8
                        export LANG=en_US.UTF-8
                        sudo add-apt-repository universe -y
                        sudo curl -sSL https://raw.githubusercontent.com/ros/rosdistro/master/ros.key \
                            -o /usr/share/keyrings/ros-archive-keyring.gpg
                        echo "deb [arch=$(dpkg --print-architecture) signed-by=/usr/share/keyrings/ros-archive-keyring.gpg] http://packages.ros.org/ros2/ubuntu ${OS_CODENAME} main" \
                            | sudo tee /etc/apt/sources.list.d/ros2.list > /dev/null
                        sudo apt update
                        sudo apt install -y "ros-${ROS_DISTRO_NAME}-desktop" ros-dev-tools python3-colcon-common-extensions
                        ok "ROS 2 (${ROS_DISTRO_NAME}) temel kurulumu tamamlandi."
                    fi
                fi
                pause_screen
                ;;
            2) check_and_install_pkgs "Temel Simulasyon (+XTerm)" "${BASE_PKGS[@]}"; pause_screen ;;
            3) check_and_install_pkgs "SLAM (Cartographer & Toolbox)" "${SLAM_PKGS[@]}"; pause_screen ;;
            4) check_and_install_pkgs "Nav2 Navigasyon" "${NAV2_PKGS[@]}"; pause_screen ;;
            5) check_and_install_pkgs "ROS-Gz (Ignition/Gz Sim)" "${GZ_PKGS[@]}"; pause_screen ;;
            6)
                ensure_xterm_required || true
                check_and_install_pkgs "Temel Simulasyon (+XTerm)" "${BASE_PKGS[@]}"
                check_and_install_pkgs "SLAM (Cartographer & Toolbox)" "${SLAM_PKGS[@]}"
                check_and_install_pkgs "Nav2 Navigasyon" "${NAV2_PKGS[@]}"
                check_and_install_pkgs "ROS-Gz (Ignition/Gz Sim)" "${GZ_PKGS[@]}"
                pause_screen
                ;;
            7)
                mkdir -p "${ROS2_WS_DIR}/src" "$MAPS_DIR"
                ok "Klasorler hazir: ${ROS2_WS_DIR}/src ve ${MAPS_DIR}"
                pause_screen
                ;;
            00|q|Q|geri) return 0 ;;
            *) warn "Gecersiz secim."; sleep 1 ;;
        esac
    done
}

# ==============================================================================
# [4] ROS 2 WORKSPACE (~/ros2_ws) DERLEME
# ==============================================================================
action_build_ws() {
    prepare_env
    section "ROS 2 Workspace Derleme (${ROS2_WS_DIR})"
    tip "Python kodlarini (orn. nav2_devriye.py) sik duzenliyorsaniz [2] (--symlink-install) secin; degisiklikler aninda gecerli olur."
    tip "Yeni paket eklediginizde veya C++ degistirdiginizde [1] veya [3] ile derleyip bu script icinden direkt calistirabilirsiniz."
    echo ""
    if [ ! -d "${ROS2_WS_DIR}/src" ]; then
        warn "${ROS2_WS_DIR}/src klasoru henuz yok!"
        if confirm_yn "Simdi bos workspace klasoru olusturulsun mu (${ROS2_WS_DIR}/src)?" "e"; then
            mkdir -p "${ROS2_WS_DIR}/src"
            ok "Olusturuldu: ${ROS2_WS_DIR}/src"
        else
            pause_screen
            return 1
        fi
    fi

    if ! command -v colcon >/dev/null 2>&1; then
        err "'colcon' bulunamadi! [3 -> 1] veya 'sudo apt install python3-colcon-common-extensions' ile kurun."
        pause_screen
        return 1
    fi

    echo "Mevcut paketler (src/):"
    ls -1 "${ROS2_WS_DIR}/src" | sed 's/^/  - /'
    echo ""
    echo "  1) Tum workspace'i derle (colcon build)"
    echo "  2) Tum workspace'i symlink ile derle (colcon build --symlink-install)"
    echo "  3) Sadece tek bir paketi derle (orn: engel_kacis)"
    echo "  0) Geri don"
    echo ""
    read -r -p "Seciminiz: " sub

    case "$sub" in
        1)
            (cd "$ROS2_WS_DIR" && colcon build) && ok "Derleme tamamlandi." || err "Derleme basarisiz!"
            prepare_env
            pause_screen
            ;;
        2)
            (cd "$ROS2_WS_DIR" && colcon build --symlink-install) && ok "Symlink derleme tamamlandi." || err "Derleme basarisiz!"
            prepare_env
            pause_screen
            ;;
        3)
            read -r -p "Paket adi [engel_kacis]: " pkg_name
            pkg_name="${pkg_name:-engel_kacis}"
            (cd "$ROS2_WS_DIR" && colcon build --packages-select "$pkg_name") \
                && ok "'${pkg_name}' derlendi." || err "'${pkg_name}' derlenemedi!"
            prepare_env
            pause_screen
            ;;
        0) return 0 ;;
        *) warn "Gecersiz secim."; sleep 1 ;;
    esac
}

# ==============================================================================
# [5] SENARYO 1: TEMEL SIMULASYON (Gazebo + RViz2 + Kontrol)
# ==============================================================================
scenario_basic_sim() {
    prepare_env
    check_gui_ready || { pause_screen; return 1; }

    section "Senaryo 1: Temel Simulasyon"
    echo "  Robot Modeli : $TB3_MODEL"
    echo "  Dunya        : $GAZEBO_WORLD"
    echo ""
    tip "Ne zaman kullanilir? Gazebo dunyasini, LiDAR taramasini (/scan) ve robot surusunu hizlica test etmek icin."
    tip "Farkli dunya veya robot modeli icin once ana menuden [10] Ayarlar'i degistirebilirsiniz."
    echo ""
    echo "Kontrol aracini secin:"
    echo "  1) RQt Robot Steering (GUI slider - fare ile kolay surus)"
    echo "  2) Klavye Teleop (W/A/S/D/X tuslari ile klavyeden surus)"
    echo "  3) Kontrol araci acma (sadece Gazebo + RViz2)"
    read -r -p "Secim [1]: " ctrl_choice
    ctrl_choice="${ctrl_choice:-1}"

    cleanup_gazebo
    local pids=()

    info "[1/3] Gazebo baslatiliyor (${GAZEBO_WORLD})..."
    launch_in_xterm "1 - Gazebo (${TB3_MODEL})" "90x24+0+0" "ros2 launch turtlebot3_gazebo ${GAZEBO_WORLD}"
    pids+=("$LAST_LAUNCHED_PID")
    info "Gazebo ve topic'lerin ayaga kalkmasi icin ${WAIT_GAZEBO} sn bekleniyor..."
    sleep "$WAIT_GAZEBO"

    info "[2/3] RViz2 baslatiliyor..."
    launch_in_xterm "2 - RViz2" "90x24+600+0" "ros2 launch turtlebot3_bringup rviz2.launch.py"
    pids+=("$LAST_LAUNCHED_PID")
    sleep 3

    case "$ctrl_choice" in
        1)
            info "[3/3] RQt Robot Steering baslatiliyor..."
            launch_in_xterm "3 - Robot Steering" "90x24+0+400" "ros2 run rqt_robot_steering rqt_robot_steering"
            pids+=("$LAST_LAUNCHED_PID")
            ;;
        2)
            info "[3/3] TurtleBot3 Klavye Teleop baslatiliyor..."
            launch_in_xterm "3 - Teleop Keyboard" "90x24+0+400" "ros2 run turtlebot3_teleop teleop_keyboard"
            pids+=("$LAST_LAUNCHED_PID")
            ;;
        3)
            info "[3/3] Kontrol araci atlandi."
            ;;
    esac

    echo ""
    tip "SIMDI NE YAPMALI?"
    echo "   1) Gazebo ve RViz2 pencerelerinin tam acilmasini bekleyin."
    echo "   2) RQt slider'lari (veya Klavye Teleop penceresinde W/A/S/D, durmak icin Space/S) ile robotu surun."
    echo "   3) RViz2'de lazer taramasinin (/scan) ve robot hareketinin eszamanli degistigini gorun."
    echo "   4) Bitince bu terminalde [k] (veya Ctrl+C) ile her seyi temizce kapatin."

    scenario_control_prompt "Temel Simulasyon" "normal" "${pids[@]}"
}

# ==============================================================================
# [6] SENARYO 2: SLAM HARITALAMA (Cartographer / SLAM Toolbox)
# ==============================================================================
scenario_slam() {
    prepare_env
    check_gui_ready || { pause_screen; return 1; }

    section "Senaryo 2: SLAM Haritalama"
    echo "  Robot Modeli : $TB3_MODEL"
    echo "  Dunya        : $GAZEBO_WORLD"
    echo ""
    tip "Ne zaman kullanilir? Secili Gazebo dunyasini gezerek sifirdan 2D harita (.yaml + .pgm) cikarmak icin."
    tip "Eski taramalarinizdan bagimsizdir: [10] Ayarlar'dan baska bir dunya (orn. turtlebot3_house) secip yeni harita cikarabilirsiniz."
    echo ""
    echo "SLAM motorunu secin:"
    echo "  1) Cartographer SLAM + RViz2 (hizli ve otomatik RViz2 acilisi)"
    echo "  2) SLAM Toolbox (online_async - buyuk haritalar & loop-closure icin guclu)"
    read -r -p "Secim [1]: " slam_engine
    slam_engine="${slam_engine:-1}"

    echo ""
    echo "Robot surus aracini secin:"
    echo "  1) RQt Robot Steering (GUI)"
    echo "  2) Klavye Teleop (turtlebot3_teleop)"
    read -r -p "Secim [1]: " ctrl_choice
    ctrl_choice="${ctrl_choice:-1}"

    cleanup_gazebo
    local pids=()

    info "[1/3] Gazebo baslatiliyor (${GAZEBO_WORLD})..."
    launch_in_xterm "1 - Gazebo (${TB3_MODEL})" "90x24+0+0" "ros2 launch turtlebot3_gazebo ${GAZEBO_WORLD}"
    pids+=("$LAST_LAUNCHED_PID")
    sleep "$WAIT_GAZEBO"

    if [ "$slam_engine" == "2" ]; then
        info "[2/3] SLAM Toolbox (online_async) baslatiliyor..."
        launch_in_xterm "2 - SLAM Toolbox" "90x24+600+0" "ros2 launch slam_toolbox online_async_launch.py use_sim_time:=True"
        pids+=("$LAST_LAUNCHED_PID")
        sleep 3
        info "RViz2 baslatiliyor..."
        launch_in_xterm "2b - RViz2" "90x24+600+380" "ros2 launch turtlebot3_bringup rviz2.launch.py"
        pids+=("$LAST_LAUNCHED_PID")
    else
        info "[2/3] Cartographer SLAM + RViz2 baslatiliyor..."
        launch_in_xterm "2 - Cartographer SLAM & RViz2" "90x24+600+0" "ros2 launch turtlebot3_cartographer cartographer.launch.py use_sim_time:=True"
        pids+=("$LAST_LAUNCHED_PID")
    fi
    sleep 4

    if [ "$ctrl_choice" == "2" ]; then
        info "[3/3] Klavye Teleop baslatiliyor..."
        launch_in_xterm "3 - Teleop Keyboard" "90x24+0+400" "ros2 run turtlebot3_teleop teleop_keyboard"
        pids+=("$LAST_LAUNCHED_PID")
    else
        info "[3/3] RQt Robot Steering baslatiliyor..."
        launch_in_xterm "3 - Robot Steering" "90x24+0+400" "ros2 run rqt_robot_steering rqt_robot_steering"
        pids+=("$LAST_LAUNCHED_PID")
    fi

    echo ""
    tip "HARITA TARAMA & KAYDETME REHBERI (ADIM ADIM):"
    echo "   1) Robotu RQt veya Klavye Teleop ile YAVASCA tum koridor ve duvar kenarlarindan gecirin."
    echo "   2) RViz2'de siyah duvarlar ve gri acik alanlar eksiksiz olusana kadar dolasin."
    echo "   3) Harita hazir oldugunda SLAM'i KAPATMADAN bu terminalde [s] tusuna basin -> Harita ~/haritalar/ altina kaydedilir!"
    echo "   4) Kaydettikten sonra [k] ile SLAM'i kapatip ana menuden [7] Nav2 ile yeni haritanizda navigasyona gecebilirsiniz."

    scenario_control_prompt "SLAM Haritalama" "slam" "${pids[@]}"
}

# ==============================================================================
# [7] SENARYO 3: NAV2 OTONOM NAVIGASYON
# ==============================================================================
scenario_nav2() {
    prepare_env
    check_gui_ready || { pause_screen; return 1; }

    section "Senaryo 3: Nav2 Otonom Navigasyon"
    echo "  Robot Modeli : $TB3_MODEL"
    echo "  Dunya        : $GAZEBO_WORLD"
    echo "  Harita       : $ACTIVE_MAP"
    echo "  Parametreler : $ACTIVE_PARAMS"
    echo ""
    tip "Harita ile Gazebo dunyasinin birbiriyle eslesmesi gerekir (farkli harita/dunya icin [10] Ayarlar)."
    echo ""

    if [ ! -f "$ACTIVE_MAP" ]; then
        err "Harita dosyasi bulunamadi: $ACTIVE_MAP"
        warn "Menuden [10] Ayarlar ile gecerli bir harita secin veya SLAM ile harita olusturun."
        pause_screen
        return 1
    fi

    local nav_cmd="ros2 launch turtlebot3_navigation2 navigation2.launch.py use_sim_time:=True map:=${ACTIVE_MAP}"
    if [ -f "$ACTIVE_PARAMS" ]; then
        nav_cmd+=" params_file:=${ACTIVE_PARAMS}"
    else
        warn "Ozel parametre dosyasi bulunamadi (${ACTIVE_PARAMS}), varsayilan Nav2 parametreleri kullanilacak."
    fi

    cleanup_gazebo
    local pids=()

    info "[1/2] Gazebo baslatiliyor (${GAZEBO_WORLD})..."
    launch_in_xterm "1 - Gazebo (${TB3_MODEL})" "90x24+0+0" "ros2 launch turtlebot3_gazebo ${GAZEBO_WORLD}"
    pids+=("$LAST_LAUNCHED_PID")
    info "Gazebo icin ${WAIT_NAV2} sn bekleniyor..."
    sleep "$WAIT_NAV2"

    info "[2/2] Nav2 + RViz2 baslatiliyor..."
    launch_in_xterm "2 - Nav2 & RViz2" "90x24+600+0" "$nav_cmd"
    pids+=("$LAST_LAUNCHED_PID")

    echo ""
    tip "NAV2 KULLANIM REHBERI (ADIM ADIM):"
    echo "   1) RViz2 acildiginda ust arac cubugundan '2D Pose Estimate' butonuna tiklayin."
    echo "   2) Haritada robotun Gazebo'daki baslangic noktasina tiklayip burnunun baktigi yone dogru ok surukleyin."
    echo "   3) Yesil/kirmizi lazer noktalarinin siyah duvarlarla cakistigini gorun (AMCL konumlandi)."
    echo "   4) Simdi 'Nav2 Goal' butonuna tiklayip gitmek istediginiz noktaya ok surukleyin -> Robot otonom gider!"

    scenario_control_prompt "Nav2 Otonom Navigasyon" "normal" "${pids[@]}"
}

# ==============================================================================
# [8] SENARYO 4: OTONOM DEVRIYE (Gazebo + Nav2 + engel_kacis/nav2_devriye)
# ==============================================================================
scenario_patrol() {
    prepare_env
    check_gui_ready || { pause_screen; return 1; }

    section "Senaryo 4: Otonom Devriye (engel_kacis / nav2_devriye)"
    echo "  Robot Modeli : $TB3_MODEL"
    echo "  Dunya        : $GAZEBO_WORLD"
    echo "  Harita       : $ACTIVE_MAP"
    echo "  Parametreler : $ACTIVE_PARAMS"
    echo ""
    tip "nav2_devriye.py, baslangic konumunu otomatik (0.0, 0.0) verir ve tanimli guvenli noktalar arasinda rastgele devriye atar."
    tip "Farkli bir haritada devriye yaptiracaksaniz ~/ros2_ws/src/engel_kacis/engel_kacis/nav2_devriye.py koordinatlarini guncelleyip [4] ile derleyin."
    echo ""

    if [ ! -f "$ACTIVE_MAP" ]; then
        err "Harita dosyasi bulunamadi: $ACTIVE_MAP"
        pause_screen
        return 1
    fi

    if ! ros2 pkg list 2>/dev/null | grep -qx "engel_kacis"; then
        warn "'engel_kacis' paketi install icinde gorunmuyor!"
        if [ -d "${ROS2_WS_DIR}/src/engel_kacis" ]; then
            if confirm_yn "Simdi ~/ros2_ws icinde 'engel_kacis' paketini derlemek ister misiniz?" "e"; then
                (cd "$ROS2_WS_DIR" && colcon build --packages-select engel_kacis) || {
                    err "Derleme basarisiz!"
                    pause_screen
                    return 1
                }
                prepare_env
            else
                pause_screen
                return 1
            fi
        else
            err "${ROS2_WS_DIR}/src/engel_kacis bulunamadi (bu ozel bir kullanici paketidir)."
            tip "Sifir bir Linux/WSL kurulumundaysaniz standart otonom navigasyon icin [7] Nav2 Navigasyon senaryosunu kullanabilirsiniz."
            pause_screen
            return 1
        fi
    fi

    local nav_cmd="ros2 launch turtlebot3_navigation2 navigation2.launch.py use_sim_time:=True map:=${ACTIVE_MAP}"
    [ -f "$ACTIVE_PARAMS" ] && nav_cmd+=" params_file:=${ACTIVE_PARAMS}"

    cleanup_gazebo
    local pids=()

    info "[1/3] Gazebo baslatiliyor (${GAZEBO_WORLD})..."
    launch_in_xterm "1 - Gazebo (${TB3_MODEL})" "90x24+0+0" "ros2 launch turtlebot3_gazebo ${GAZEBO_WORLD}"
    pids+=("$LAST_LAUNCHED_PID")
    info "Gazebo icin ${WAIT_NAV2} sn bekleniyor..."
    sleep "$WAIT_NAV2"

    info "[2/3] Nav2 + RViz2 baslatiliyor..."
    launch_in_xterm "2 - Nav2 & RViz2" "90x24+600+0" "$nav_cmd"
    pids+=("$LAST_LAUNCHED_PID")
    info "Nav2 icin 6 sn bekleniyor..."
    sleep 6

    info "[3/3] Otonom Devriye dugumu baslatiliyor (ros2 run engel_kacis nav2_devriye)..."
    launch_in_xterm "3 - Otonom Devriye (Python)" "90x24+0+400" "ros2 run engel_kacis nav2_devriye"
    pids+=("$LAST_LAUNCHED_PID")

    echo ""
    tip "OTONOM DEVRIYE REHBERI:"
    echo "   1) 3. pencerede 'Nav2 aktif! Yeni harita koordinatlarinda rastgele devriye basliyor...' yazisini bekleyin."
    echo "   2) Robotun RViz2 ve Gazebo'da engellerden kacinip hedeflere gitmesini izleyin (elle 2D Pose vermenize gerek yok)."
    echo "   3) Durdurmak icin bu terminalde [k] (veya Ctrl+C) yapin."

    scenario_control_prompt "Otonom Devriye Sistemi" "normal" "${pids[@]}"
}

# ==============================================================================
# [9] MANUEL / MODULER TEKIL BILESEN BASLATICI
# ==============================================================================
action_modular_menu() {
    prepare_env
    while true; do
        clear
        section "Manuel / Moduler Bilesen Baslatici (Tek Tek)"
        echo -e "  ${C_GRAY}Aktif: Model=${TB3_MODEL} | Dunya=${GAZEBO_WORLD} | Harita=$(basename "$ACTIVE_MAP")${C_RESET}"
        tip "Kendi ozel akisinizi kurmak icin once [1] Gazebo'yu acip ~8 sn bekleyin, sonra istediginiz modulleri ustune ekleyin."
        tip "SLAM acikken haritayi kaydetmek icin dogrudan [s] veya [9] tusuna basabilirsiniz."
        echo ""
        echo "  1) Sadece Gazebo Dunyasi baslat (${GAZEBO_WORLD})"
        echo "  2) Sadece RViz2 baslat (turtlebot3_bringup)"
        echo "  3) Sadece RQt Robot Steering baslat"
        echo "  4) Sadece Klavye Teleop baslat (turtlebot3_teleop)"
        echo "  5) Sadece Cartographer SLAM baslat"
        echo "  6) Sadece SLAM Toolbox (online_async) baslat"
        echo "  7) Sadece Nav2 + RViz2 baslat (aktif harita & params ile)"
        echo "  8) Sadece Otonom Devriye Python dugumu (engel_kacis / nav2_devriye)"
        echo "  9) [s] Aktif SLAM Haritasini Kaydet (map_saver_cli -> ~/haritalar/)"
        echo " 10) ROS 2 Topic / Node / TF Durumunu Goruntule (anlik kontrol)"
        echo " 11) Yeni Hazir ROS 2 Terminali Ac (xterm)"
        echo "  0) Ana menuye don"
        echo ""
        read -r -p "Seciminiz: " sub

        case "$sub" in
            1)
                check_gui_ready || { pause_screen; continue; }
                if pgrep -x gzserver >/dev/null 2>&1; then
                    confirm_yn "Mevcut Gazebo sureci tespit edildi. Once kapatilsin mi?" "e" && cleanup_gazebo
                fi
                launch_in_xterm "Gazebo (${GAZEBO_WORLD})" "90x24+0+0" "ros2 launch turtlebot3_gazebo ${GAZEBO_WORLD}" >/dev/null
                ok "Gazebo ayri pencerede baslatildi."
                sleep 1
                ;;
            2)
                check_gui_ready || { pause_screen; continue; }
                launch_in_xterm "RViz2" "90x24+600+0" "ros2 launch turtlebot3_bringup rviz2.launch.py" >/dev/null
                ok "RViz2 baslatildi."
                sleep 1
                ;;
            3)
                check_gui_ready || { pause_screen; continue; }
                launch_in_xterm "RQt Robot Steering" "90x24+0+400" "ros2 run rqt_robot_steering rqt_robot_steering" >/dev/null
                ok "RQt Robot Steering baslatildi."
                sleep 1
                ;;
            4)
                check_gui_ready || { pause_screen; continue; }
                launch_in_xterm "Teleop Keyboard" "90x24+0+400" "ros2 run turtlebot3_teleop teleop_keyboard" >/dev/null
                ok "Klavye Teleop baslatildi."
                sleep 1
                ;;
            5)
                check_gui_ready || { pause_screen; continue; }
                launch_in_xterm "Cartographer SLAM" "90x24+600+0" "ros2 launch turtlebot3_cartographer cartographer.launch.py use_sim_time:=True" >/dev/null
                ok "Cartographer SLAM baslatildi."
                sleep 1
                ;;
            6)
                check_gui_ready || { pause_screen; continue; }
                launch_in_xterm "SLAM Toolbox" "90x24+600+0" "ros2 launch slam_toolbox online_async_launch.py use_sim_time:=True" >/dev/null
                ok "SLAM Toolbox baslatildi."
                sleep 1
                ;;
            7)
                check_gui_ready || { pause_screen; continue; }
                if [ ! -f "$ACTIVE_MAP" ]; then
                    err "Harita bulunamadi: $ACTIVE_MAP"
                    pause_screen
                    continue
                fi
                local cmd="ros2 launch turtlebot3_navigation2 navigation2.launch.py use_sim_time:=True map:=${ACTIVE_MAP}"
                [ -f "$ACTIVE_PARAMS" ] && cmd+=" params_file:=${ACTIVE_PARAMS}"
                launch_in_xterm "Nav2 & RViz2" "90x24+600+0" "$cmd" >/dev/null
                ok "Nav2 + RViz2 baslatildi."
                sleep 1
                ;;
            8)
                check_gui_ready || { pause_screen; continue; }
                launch_in_xterm "Otonom Devriye" "90x24+0+400" "ros2 run engel_kacis nav2_devriye" >/dev/null
                ok "nav2_devriye baslatildi."
                sleep 1
                ;;
            9|s|S)
                save_current_map
                pause_screen
                ;;
            10)
                section "Aktif ROS 2 Dugumleri"
                ros2 node list 2>/dev/null || warn "Node listesi alinamadi."
                section "Aktif ROS 2 Topic'leri"
                ros2 topic list 2>/dev/null || warn "Topic listesi alinamadi."
                pause_screen
                ;;
            11)
                check_gui_ready || { pause_screen; continue; }
                launch_in_xterm "ROS 2 Hazir Terminal (${ROS_DISTRO_NAME})" "100x28+120+120" "echo 'Platform: ${PLATFORM_LABEL} | ROS 2 (${ROS_DISTRO_NAME}) ortami yuklendi.'; [ '${HAS_CUDA}' -eq 1 ] && nvcc --version 2>/dev/null | grep release || echo 'Mod: CUDA olmadan / CPU-OpenGL'" >/dev/null
                ok "Hazir terminal acildi."
                sleep 1
                ;;
            0) return 0 ;;
            *) warn "Gecersiz secim."; sleep 1 ;;
        esac
    done
}

# ==============================================================================
# [10] SIMULASYON AYARLARI
# ==============================================================================
action_settings() {
    while true; do
        clear
        section "Simulasyon Yapilandirma Ayarlari"
        tip "Bu ayarlar eski .sh dosyalarini degistirmez; sadece bu oturumdaki yeni baslatilan simulasyonlari etkiler."
        tip "Farkli bir ortamda ayri tarama yapmak icin [2] Dunya'yi degistirip [6] SLAM -> [s] Harita Kaydet yolunu izleyin."
        echo ""
        echo "  1) TurtleBot3 Modeli      : ${TB3_MODEL}"
        echo "  2) Gazebo Dunyasi         : ${GAZEBO_WORLD}"
        echo "  3) Aktif Harita (.yaml)   : ${ACTIVE_MAP}"
        echo "  4) Nav2 Parametre (.yaml) : ${ACTIVE_PARAMS}"
        echo "  5) RMW Implementation     : ${RMW_IMPL}"
        echo "  6) Gazebo Bekleme Suresi  : ${WAIT_GAZEBO} sn (Nav2 icin: ${WAIT_NAV2} sn)"
        echo "  0) Ana menuye don"
        echo ""
        read -r -p "Degistirmek istediginiz ayar: " sub

        case "$sub" in
            1)
                echo "  1) burger"
                echo "  2) waffle"
                echo "  3) waffle_pi"
                read -r -p "Model secin [1-3]: " m
                case "$m" in
                    1) TB3_MODEL="burger" ;;
                    2) TB3_MODEL="waffle" ;;
                    3) TB3_MODEL="waffle_pi" ;;
                    *) warn "Degisiklik yapilmadi." ;;
                esac
                ;;
            2)
                echo "  1) turtlebot3_world.launch.py      (Varsayilan 9 sutunlu dunya)"
                echo "  2) turtlebot3_house.launch.py      (Ev ortami)"
                echo "  3) empty_world.launch.py           (Bos dunya)"
                echo "  4) turtlebot3_dqn_stage1.launch.py (DQN Stage 1)"
                echo "  5) turtlebot3_dqn_stage2.launch.py (DQN Stage 2)"
                echo "  6) turtlebot3_dqn_stage3.launch.py (DQN Stage 3)"
                echo "  7) turtlebot3_dqn_stage4.launch.py (DQN Stage 4)"
                read -r -p "Dunya secin [1-7]: " w
                case "$w" in
                    1) GAZEBO_WORLD="turtlebot3_world.launch.py" ;;
                    2) GAZEBO_WORLD="turtlebot3_house.launch.py" ;;
                    3) GAZEBO_WORLD="empty_world.launch.py" ;;
                    4) GAZEBO_WORLD="turtlebot3_dqn_stage1.launch.py" ;;
                    5) GAZEBO_WORLD="turtlebot3_dqn_stage2.launch.py" ;;
                    6) GAZEBO_WORLD="turtlebot3_dqn_stage3.launch.py" ;;
                    7) GAZEBO_WORLD="turtlebot3_dqn_stage4.launch.py" ;;
                    *) warn "Degisiklik yapilmadi." ;;
                esac
                ;;
            3)
                echo "Mevcut haritalar (${MAPS_DIR}):"
                local maps=()
                local idx=1
                shopt -s nullglob
                for f in "${MAPS_DIR}"/*.yaml; do
                    if grep -q "^image:" "$f" 2>/dev/null; then
                        maps+=("$f")
                        echo "  ${idx}) $(basename "$f") ($f)"
                        ((idx++))
                    fi
                done
                shopt -u nullglob
                echo "  ${idx}) Manuel yol gir"
                read -r -p "Secim: " mc
                if [[ "$mc" =~ ^[0-9]+$ ]] && [ "$mc" -ge 1 ] && [ "$mc" -lt "$idx" ]; then
                    ACTIVE_MAP="${maps[$((mc - 1))]}"
                elif [ "$mc" == "$idx" ]; then
                    read -r -p "Tam harita .yaml yolu: " custom_map
                    [ -n "$custom_map" ] && ACTIVE_MAP="$custom_map"
                fi
                ;;
            4)
                echo "Mevcut parametre/yaml dosyalari (${MAPS_DIR}):"
                ls -1 "${MAPS_DIR}"/*.yaml 2>/dev/null | sed 's/^/  - /'
                read -r -p "Parametre .yaml tam yolu [${ACTIVE_PARAMS}]: " custom_p
                [ -n "$custom_p" ] && ACTIVE_PARAMS="$custom_p"
                ;;
            5)
                echo "  1) rmw_cyclonedds_cpp (WSL2 icin onerilen)"
                echo "  2) rmw_fastrtps_cpp   (ROS 2 varsayilani)"
                read -r -p "RMW secin [1-2]: " r
                case "$r" in
                    1) RMW_IMPL="rmw_cyclonedds_cpp" ;;
                    2) RMW_IMPL="rmw_fastrtps_cpp" ;;
                esac
                ;;
            6)
                read -r -p "Temel/SLAM Gazebo bekleme suresi (sn) [${WAIT_GAZEBO}]: " wg
                [[ "$wg" =~ ^[0-9]+$ ]] && WAIT_GAZEBO="$wg"
                read -r -p "Nav2/Devriye Gazebo bekleme suresi (sn) [${WAIT_NAV2}]: " wn
                [[ "$wn" =~ ^[0-9]+$ ]] && WAIT_NAV2="$wn"
                ;;
            0) return 0 ;;
            *) warn "Gecersiz secim."; sleep 1 ;;
        esac
    done
}

# ==============================================================================
# [11] AKTIF SURECLERI LISTELE & TEMIZLE
# ==============================================================================
action_process_manager() {
    section "Aktif ROS 2 / Gazebo / XTerm Surecleri"
    tip "Gazebo donarsa veya yeni simulasyon acilmazsa [1], sadece bu scriptin pencereleri icin [2], tam temizlik icin [3] secin."
    echo ""
    local procs
    procs="$(pgrep -af 'gzserver|gzclient|rviz2|cartographer|slam_toolbox|nav2|rqt_robot_steering|nav2_devriye|teleop_keyboard|xterm' 2>/dev/null | grep -v "ros2_merkez.sh" || true)"
    if [ -z "$procs" ]; then
        ok "Arka planda calisan ROS 2 / Gazebo sureci yok."
    else
        echo "$procs"
    fi

    echo ""
    echo "  1) Sadece Gazebo sureclerini kapat (gzserver, gzclient)"
    echo "  2) Bu scriptin actigi tum xterm pencerelerini + Gazebo'yu kapat"
    echo "  3) TUM ROS 2 / Gazebo / RViz2 / Nav2 / RQt sureclerini zorla temizle"
    echo "  0) Geri don"
    echo ""
    read -r -p "Seciminiz: " sub

    case "$sub" in
        1)
            pkill -9 gzserver gzclient 2>/dev/null || true
            ok "Gazebo surecleri temizlendi."
            pause_screen
            ;;
        2)
            stop_scenario_pids "${MANAGED_PIDS[@]}"
            MANAGED_PIDS=()
            pause_screen
            ;;
        3)
            if confirm_yn "Tum Gazebo, RViz2, Nav2, SLAM ve RQt surecleri sonlandirilsin mi?" "n"; then
                stop_scenario_pids "${MANAGED_PIDS[@]}"
                MANAGED_PIDS=()
                pkill -9 -f 'rviz2|cartographer|slam_toolbox|bt_navigator|controller_server|planner_server|amcl|map_server|rqt_robot_steering|nav2_devriye|robot_state_publisher' 2>/dev/null || true
                ok "Tum simülasyon surecleri temizlendi."
            fi
            pause_screen
            ;;
        0) return 0 ;;
    esac
}

# ==============================================================================
# CIKIS YONETIMI
# ==============================================================================
action_exit() {
    local alive=0
    for p in "${MANAGED_PIDS[@]}"; do
        kill -0 "$p" 2>/dev/null && alive=1
    done
    if pgrep -x gzserver >/dev/null 2>&1 || [ "$alive" -eq 1 ]; then
        if confirm_yn "Arka planda acik kalan simulasyon/Gazebo surecleri kapatilsin mi?" "e"; then
            stop_scenario_pids "${MANAGED_PIDS[@]}"
        fi
    fi
    echo -e "${C_GREEN}Gorusmek uzere!${C_RESET}"
    exit 0
}

# ==============================================================================
# ANA MENU
# ==============================================================================
show_main_menu() {
    clear
    echo -e "${C_BOLD}${C_CYAN}======================================================================${C_RESET}"
    echo -e "${C_BOLD}${C_CYAN}     ROS 2 GLOBAL SIMULASYON KONTROL MERKEZI (LINUX / WSL2)           ${C_RESET}"
    echo -e "${C_BOLD}${C_CYAN}======================================================================${C_RESET}"
    echo -e " ${C_GRAY}Platform:${C_RESET} ${C_CYAN}${PLATFORM_LABEL}${C_RESET} | ${C_GRAY}GPU:${C_RESET} ${C_YELLOW}${GPU_SHORT}${C_RESET} | ${C_GRAY}ROS:${C_RESET} ${C_GREEN}${ROS_DISTRO_NAME}${C_RESET}"
    echo -e " ${C_GRAY}Model:${C_RESET} ${C_YELLOW}${TB3_MODEL}${C_RESET} | ${C_GRAY}Dunya:${C_RESET} ${C_YELLOW}${GAZEBO_WORLD%.launch.py}${C_RESET} | ${C_GRAY}Harita:${C_RESET} ${C_YELLOW}$(basename "$ACTIVE_MAP")${C_RESET}"
    if ! has_xterm; then
        echo -e " ${C_RED}${C_BOLD}[UYARI] XTerm EKSIK (ZORUNLU)! Simulasyon icin [3 -> 0] ile kurun.${C_RESET}"
    fi
    echo -e "${C_CYAN}----------------------------------------------------------------------${C_RESET}"
    echo -e " ${C_BOLD}${C_GREEN}[HAZIRLIK & KURULUM]${C_RESET}"
    echo -e "   1) Sistem, Platform, XTerm, GPU & ROS 2 Kontrolu ${C_GRAY}(Ilk adim: her sey hazir mi?)${C_RESET}"
    echo -e "   2) GPU, CUDA & Grafik / XTerm Hazirlama & Test   ${C_GRAY}(OpenGL/XTerm testi; CUDA opsiyonel)${C_RESET}"
    echo -e "   3) ROS 2 & Paket Kurulumu (Zorunlu XTerm dahil)  ${C_GRAY}(Eksik apt paketlerini kur)${C_RESET}"
    echo -e "   4) ROS 2 Workspace (~/ros2_ws) Hazirla & Derle   ${C_GRAY}(Kod degisince colcon build)${C_RESET}"
    echo ""
    echo -e " ${C_BOLD}${C_BLUE}[HAZIR SIMULASYON SENARYOLARI]${C_RESET}"
    echo -e "   5) Temel Simulasyon   ${C_GRAY}(Gazebo + RViz2 + RQt/Teleop -> manuel surus & test)${C_RESET}"
    echo -e "   6) SLAM Haritalama    ${C_GRAY}(Tarama yap, hazir olunca [s] ile haritayi kaydet!)${C_RESET}"
    echo -e "   7) Nav2 Navigasyon    ${C_GRAY}(Kayitli haritada 2D Pose + Nav2 Goal ile otonom surus)${C_RESET}"
    echo -e "   8) Otonom Devriye     ${C_GRAY}(Gazebo + Nav2 + engel_kacis/nav2_devriye)${C_RESET}"
    echo ""
    echo -e " ${C_BOLD}${C_MAGENTA}[MANUEL KONTROL & YONETIM]${C_RESET}"
    echo -e "   9) Tek Tek Moduler Bilesen Baslatici             ${C_GRAY}(Her modulu ayri baslat / [s] harita kaydet)${C_RESET}"
    echo -e "  10) Simulasyon Ayarlari                           ${C_GRAY}(Model, dunya, harita, RMW degistir)${C_RESET}"
    echo -e "  11) Aktif Surecleri Goruntule & Temizle           ${C_GRAY}(Takili Gazebo/ROS2 sureclerini kapat)${C_RESET}"
    echo "   0) Cikis"
    echo -e "${C_CYAN}----------------------------------------------------------------------${C_RESET}"
    echo -e " ${C_MAGENTA}[HIZLI REHBER]${C_RESET} Ilk kurulum: 1 -> 3 (XTerm+ROS2) -> 2 (Test) | Harita & Nav2: 10 -> 6 ([s] Kaydet) -> 7"
    echo -e "${C_CYAN}======================================================================${C_RESET}"
}

# Komut satiri kisayolu: --check ile dogrudan saglik kontrolu
if [[ "${1:-}" == "--check" ]]; then
    action_health_check
    if ! has_xterm; then
        exit 2
    fi
    exit 0
fi

# Ana Dongu
prepare_env
if ! has_xterm; then
    ensure_xterm_required || warn "Ana menu aciliyor ancak 'xterm' kurulana kadar GUI/simulasyon secenekleri engellenecektir."
fi
while true; do
    show_main_menu
    read -r -p "Hangi islemi yapmak istersiniz? [0-11]: " main_choice
    case "$main_choice" in
        1)  action_health_check; pause_screen ;;
        2)  action_cuda_setup ;;
        3)  action_ros2_install ;;
        4)  action_build_ws ;;
        5)  scenario_basic_sim ;;
        6)  scenario_slam ;;
        7)  scenario_nav2 ;;
        8)  scenario_patrol ;;
        9)  action_modular_menu ;;
        10) action_settings ;;
        11) action_process_manager ;;
        0|q|Q) action_exit ;;
        *)  warn "Gecersiz secim! Lutfen 0-11 arasi bir deger girin."; sleep 1 ;;
    esac
done

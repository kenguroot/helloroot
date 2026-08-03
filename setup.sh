#!/bin/bash

# Остановка скрипта при критических ошибках
set -e

# ==========================================
# Настройка цветовой палитры для вывода
# ==========================================
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
BOLD='\033[1m'
NC='\033[0m' # Возврат к стандартному цвету

# 1. Проверка прав root
if [ "$EUID" -ne 0 ]; then
  echo -e "${RED}❌ Ошибка: Запустите скрипт с правами root (через sudo).${NC}"
  exit 1
fi

# Очищаем экран перед запуском
clear

# ==========================================
# Приветственное окно
# ==========================================
echo -e "${CYAN}${BOLD}=================================================${NC}"
echo -e "${GREEN}${BOLD}            🚀 HelloRoot ver. 1.0.0 🚀            ${NC}"
echo -e "${CYAN}${BOLD}=================================================${NC}"
echo -e ""
echo -e "${YELLOW}Привет, Root! Этот скрипт выполнит базовую настройку сервера Ubuntu:${NC}"
echo -e "  ${BLUE}1.${NC} Обновит списки пакетов и установит актуальные обновления ${CYAN}(apt update & upgrade)${NC}"
echo -e "  ${BLUE}2.${NC} Установит консольный файловый менеджер ${GREEN}Midnight Commander (mc)${NC}"
echo -e "  ${BLUE}3.${NC} Назначит ${GREEN}mcedit${NC} текстовым редактором по умолчанию"
echo -e "  ${BLUE}4.${NC} Изменит ${GREEN}имя хоста (hostname)${NC} (опционально)"
echo -e "  ${BLUE}5.${NC} Добавит ваш ${YELLOW}SSH-ключ${NC} и ${RED}отключит вход по паролю${NC} (если ключ указан)"
echo -e "  ${BLUE}6.${NC} Приоритетно настроит порт ${YELLOW}SSH${NC} в 00-helloroot.conf"
echo -e "  ${BLUE}7.${NC} Настроит фаервол ${YELLOW}UFW${NC} (с возможностью полной очистки старых правил)"
echo -e "  ${BLUE}8.${NC} Настроит ответ сервера на ${YELLOW}ICMP-запросы (ping)${NC}"
echo -e ""
echo -e "${CYAN}=================================================${NC}"

# Запрос подтверждения
echo -ne "${BOLD}Начинаем? [y/N]: ${NC}"
read confirm
if [[ ! "$confirm" =~ ^[YyДд]$ ]]; then
    echo -e "\n${RED}Отмена. Скрипт остановлен. Никаких изменений не внесено.${NC}\n"
    exit 0
fi
echo -e ""

# ==========================================
# Предварительный сбор данных
# ==========================================

# 1. Запрос порта SSH
while true; do
    echo -ne "${YELLOW}Введите новый SSH порт (например, 2222, от 1 до 65535): ${NC}"
    read SSH_PORT
    if [[ "$SSH_PORT" =~ ^[0-9]+$ ]] && [ "$SSH_PORT" -ge 1 ] && [ "$SSH_PORT" -le 65535 ]; then
        break
    else
        echo -e "${RED}❌ Ошибка: Введен некорректный порт. Попробуйте еще раз.${NC}"
    fi
done

# 2. Запрос SSH-ключа
echo -e "\n${YELLOW}Вставьте ваш публичный SSH-ключ (начинается с ssh-rsa, ssh-ed25519 и т.д.):${NC}"
echo -e "${CYAN}(Или просто нажмите Enter, чтобы пропустить шаг и оставить вход по паролю)${NC}"
echo -ne "${BOLD}Ключ: ${NC}"
read -r SSH_KEY

# 3. Запрос имени хоста (hostname)
echo -e "\n${YELLOW}Введите новое имя хоста (например, cdn или cdn.myhost.com):${NC}"
echo -e "${CYAN}(Допустимы латинские буквы, цифры, дефис и точка. Нажмите Enter, чтобы не менять)${NC}"
while true; do
    echo -ne "${BOLD}Имя хоста: ${NC}"
    read -r NEW_HOSTNAME
    if [ -z "$NEW_HOSTNAME" ]; then
        break
    elif [[ "$NEW_HOSTNAME" =~ ^[a-zA-Z0-9.-]+$ ]]; then
        break
    else
        echo -e "${RED}❌ Ошибка: Недопустимые символы. Используйте только буквы, цифры, дефис (-) и точку (.).${NC}"
    fi
done

# 4. Запрос сброса UFW
echo -e "\n${YELLOW}Нужно ли полностью очистить существующие правила фаервола UFW?${NC}"
echo -e "${CYAN}(Если ответить 'y', все старые правила UFW будут сброшены к дефолтным)${NC}"
echo -ne "${BOLD}Сбросить правила UFW? [y/N]: ${NC}"
read RESET_UFW_INPUT
if [[ "$RESET_UFW_INPUT" =~ ^[YyДд]$ ]]; then
    RESET_UFW=true
else
    RESET_UFW=false
fi

# 5. Запрос дополнительных портов для UFW
echo -e "\n${YELLOW}Введите дополнительные порты для UFW (через пробел или запятую):${NC}"
echo -e "${CYAN}(Примеры: 80, 443/tcp, 8080. Нажмите Enter, чтобы пропустить)${NC}"
while true; do
    echo -ne "${BOLD}Доп. порты: ${NC}"
    read -r UFW_EXTRA_PORTS
    if [ -z "$UFW_EXTRA_PORTS" ]; then
        break
    fi

    # Автоматически заменяем запятые на пробелы
    CLEAN_PORTS=$(echo "$UFW_EXTRA_PORTS" | tr ',' ' ')

    VALID=true
    for item in $CLEAN_PORTS; do
        if ! [[ "$item" =~ ^[0-9]+(/tcp|/udp)?$ ]]; then
            echo -e "${RED}❌ Ошибка: Неверный формат элемента '$item'. Допустимы варианты вида: 80, 80/tcp, 443/udp.${NC}"
            VALID=false
            break
        fi
    done

    if [ "$VALID" = true ]; then
        UFW_EXTRA_PORTS="$CLEAN_PORTS"
        break
    fi
done

# 6. Запрос настройки ping
echo -e "\n${YELLOW}Должен ли сервер отвечать на пинги (ICMP-запросы)?${NC}"
echo -ne "${BOLD}Отвечать на ping? [Y/n]: ${NC}"
read ALLOW_PING_INPUT
if [[ "$ALLOW_PING_INPUT" =~ ^[NnНн]$ ]]; then
    DISABLE_PING=true
else
    DISABLE_PING=false
fi

echo -e "\n${GREEN}Все данные собраны. Начинаем настройку...${NC}\n"

# ==========================================
# Основной процесс выполнения
# ==========================================

echo -e "${BLUE}${BOLD}=== [1/5] Обновление системы ===${NC}"
apt update && apt upgrade -y

echo -e "\n${BLUE}${BOLD}=== [2/5] Установка Midnight Commander (mc) и настройка mcedit ===${NC}"
apt install mc -y

# Устанавливаем mcedit редактором по умолчанию глобально (для всей системы)
update-alternatives --set editor /usr/bin/mcedit

# Устанавливаем mcedit для текущего пользователя (root)
echo 'SELECTED_EDITOR="/usr/bin/mcedit"' > ~/.selected_editor
echo -e "${CYAN}✅ mcedit установлен редактором по умолчанию.${NC}"

echo -e "\n${BLUE}${BOLD}=== [3/5] Изменение имени хоста (hostname) ===${NC}"
if [ -n "$NEW_HOSTNAME" ]; then
    OLD_HOSTNAME=$(hostname)
    # Меняем имя через systemd (меняет /etc/hostname и применяет на лету)
    hostnamectl set-hostname "$NEW_HOSTNAME"
    # Меняем старое имя на новое в файле /etc/hosts
    sed -i "s/$OLD_HOSTNAME/$NEW_HOSTNAME/g" /etc/hosts
    echo -e "${CYAN}✅ Имя хоста успешно изменено с '${OLD_HOSTNAME}' на '${NEW_HOSTNAME}'${NC}"
else
    echo -e "${CYAN}Шаг пропущен. Имя хоста осталось прежним: $(hostname)${NC}"
fi

echo -e "\n${BLUE}${BOLD}=== [4/5] Настройка SSH-ключа ===${NC}"
if [ -n "$SSH_KEY" ]; then
    mkdir -p /root/.ssh
    chmod 700 /root/.ssh
    touch /root/.ssh/authorized_keys
    chmod 600 /root/.ssh/authorized_keys

    if ! grep -qF "$SSH_KEY" /root/.ssh/authorized_keys; then
        echo "$SSH_KEY" >> /root/.ssh/authorized_keys
        echo -e "${CYAN}✅ SSH-ключ успешно добавлен в /root/.ssh/authorized_keys${NC}"
    else
        echo -e "${YELLOW}⚠️  Этот SSH-ключ уже присутствует в authorized_keys.${NC}"
    fi
else
    echo -e "${CYAN}Шаг с добавлением SSH-ключа пропущен.${NC}"
fi

echo -e "\n${BLUE}${BOLD}=== [5/5] Конфигурация SSH, UFW и сетевых параметров ===${NC}"

# Удаляем старые файлы предыдущих версий (если они были созданы)
rm -f /etc/ssh/sshd_config.d/custom_port.conf
rm -f /etc/ssh/sshd_config.d/disable_password.conf
rm -f /etc/ssh/sshd_config.d/00-helloroot.conf

# Создаем единый приоритетный файл 00-helloroot.conf
cat <<EOF > /etc/ssh/sshd_config.d/00-helloroot.conf
# Конфигурация HelloRoot (Высший приоритет)
Port $SSH_PORT
EOF

if [ -n "$SSH_KEY" ]; then
    cat <<EOF >> /etc/ssh/sshd_config.d/00-helloroot.conf
PasswordAuthentication no
KbdInteractiveAuthentication no
EOF
    echo -e "${CYAN}🔒 Вход по паролю перекрыт в 00-helloroot.conf (PasswordAuthentication no).${NC}"
else
    echo -e "${CYAN}🔑 Вход по паролю остается разрешенным.${NC}"
fi

echo -e "${CYAN}📌 Порт $SSH_PORT зафиксирован в 00-helloroot.conf.${NC}"

# Настройка сервиса SSH под особенности Ubuntu 24.04 (ssh.socket)
if systemctl is-active --quiet ssh.socket; then
    systemctl disable --now ssh.socket
    systemctl enable --now ssh
else
    systemctl restart ssh
fi

# Настройка ping (ICMP)
if [ "$DISABLE_PING" = true ]; then
    echo "net.ipv4.icmp_echo_ignore_all = 1" > /etc/sysctl.d/99-disable-ping.conf
    sysctl -w net.ipv4.icmp_echo_ignore_all=1 >/dev/null
    echo -e "${CYAN}🚫 Ответ на ping (ICMP) заблокирован.${NC}"
else
    echo "net.ipv4.icmp_echo_ignore_all = 0" > /etc/sysctl.d/99-disable-ping.conf
    sysctl -w net.ipv4.icmp_echo_ignore_all=0 >/dev/null
    echo -e "${CYAN}✅ Ответ на ping (ICMP) разрешен.${NC}"
fi

# Настройка правил фаервола UFW
if command -v ufw >/dev/null 2>&1; then
    if [ "$RESET_UFW" = true ]; then
        echo -e "${YELLOW}Сбрасываем существующие правила UFW...${NC}"
        ufw --force reset >/dev/null
        ufw default deny incoming >/dev/null
        ufw default allow outgoing >/dev/null
        echo -e "${CYAN}✅ Правила UFW успешно очищены.${NC}"
    fi

    echo -e "${YELLOW}Разрешаем порт SSH ($SSH_PORT/tcp) в UFW...${NC}"
    ufw allow "$SSH_PORT"/tcp >/dev/null

    if [ -n "$UFW_EXTRA_PORTS" ]; then
        for PORT_ENTRY in $UFW_EXTRA_PORTS; do
            ufw allow "$PORT_ENTRY" >/dev/null
            echo -e "${CYAN}✅ Разрешен дополнительный порт в UFW: $PORT_ENTRY${NC}"
        done
    fi

    # Включаем UFW, если он был выключен или сброшен
    ufw --force enable >/dev/null
    ufw reload >/dev/null
fi

# ==========================================
# Финал
# ==========================================
echo -e "\n${GREEN}${BOLD}--------------------------------------------------${NC}"
echo -e "${GREEN}✅ Настройка успешно завершена!${NC}"
if [ -n "$NEW_HOSTNAME" ]; then
    echo -e "${CYAN}🖥  Имя сервера (Hostname): ${BOLD}$NEW_HOSTNAME${NC}"
fi
echo -e "${CYAN}📌 Новый порт SSH: ${BOLD}$SSH_PORT${NC}"
if [ -n "$SSH_KEY" ]; then
    echo -e "${CYAN}🔑 SSH-ключ авторизован | 🔒 Вход по паролю: ${RED}ОТКЛЮЧЕН${NC}"
else
    echo -e "${YELLOW}🔑 Вход по паролю: ВКЛЮЧЕН (ключ не был указан)${NC}"
fi

if [ "$RESET_UFW" = true ]; then
    echo -e "${CYAN}🛡  Фаервол UFW: ${RED}СБРОШЕН ДО ДЕФОЛТА${CYAN} и перенастроен${NC}"
fi

if [ -n "$UFW_EXTRA_PORTS" ]; then
    echo -e "${CYAN}🛡  Открыты доп. порты UFW: ${BOLD}$UFW_EXTRA_PORTS${NC}"
fi

if [ "$DISABLE_PING" = true ]; then
    echo -e "${CYAN}📡 Ответ на ping: ${RED}ОТКЛЮЧЕН${NC}"
else
    echo -e "${CYAN}📡 Ответ на ping: ${GREEN}ВКЛЮЧЕН${NC}"
fi
echo -e "${GREEN}${BOLD}--------------------------------------------------${NC}"

echo -e "\n${RED}${BOLD}⚠️  ВАЖНО: Не закрывайте эту сессию!${NC}"
echo -e "Откройте новое окно терминала и проверьте подключение:"
if [ -n "$SSH_KEY" ]; then
    echo -e "${YELLOW}ssh -i /путь/к/приватному/ключу -p $SSH_PORT root@<IP_ВАШЕГО_СЕРВЕРА>${NC}\n"
else
    echo -e "${YELLOW}ssh -p $SSH_PORT root@<IP_ВАШЕГО_СЕРВЕРА>${NC}\n"
fi

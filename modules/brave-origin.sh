#!/usr/bin/env bash
# Module: brave-origin
# DESC: brave-origin-browser
# DEFAULT: off
# ORDER: 180
# Called by install-packages.sh orchestrator

install_brave_origin() {
    printf "${YELLOW}Installing brave-origin-browser...\n${NC}"
    sudo curl -fsSLo /usr/share/keyrings/brave-browser-nightly-archive-keyring.gpg https://brave-browser-apt-nightly.s3.brave.com/brave-browser-nightly-archive-keyring.gpg
    sudo curl -fsSLo /etc/apt/sources.list.d/brave-browser-nightly.sources https://brave-browser-apt-nightly.s3.brave.com/brave-browser.sources
    sudo apt-get update
    sudo apt-get -y install brave-origin-nightly
    # Check if brave-origin-browser-nightly is installed into the system at /opt/brave.com/brave-origin-nightly/brave and create a symbolic link to /usr/local/bin/brave
    # This will allow the user to run brave-origin-browser-nightly from the command line by simply typing "brave" 
    #and enable default brave browser integration with the system and applications that will look for the brave executable in the PATH.
    if [ -f "/opt/brave.com/brave-origin-nightly/brave" ]; then
        sudo ln -sf /opt/brave.com/brave-origin-nightly/brave /usr/local/bin/brave
    fi
    # Check also if keepassxc is installed and if so, create brave-origin-nightly browser integration with keepassxc 
    # by copying the brave-origin Native Messaging Host manifest file to brave-origin-nightly's native messaging hosts directory.
    # Ref: https://www.reddit.com/r/KeePass/comments/1tfxulw/keepassxc_plugin_not_connecting_on_brave/
    if command -v keepassxc >/dev/null 2>&1; then
        sudo mkdir -p /opt/brave.com/brave-origin-nightly/NativeMessagingHosts
        sudo cp ~/.config/BraveSoftware/Brave-Browser/NativeMessagingHosts/org.keepassxc.keepassxc_browser.json /opt/brave.com/brave-origin-nightly/NativeMessagingHosts/
        printf "${YELLOW}Brave-origin-browser integration with keepassxc has been enabled.\n${NC}"
        printf "${CYAN}Configure KeePassXC: In Settings → Browser Integration → Advanced:\n\tBrowser type: Chromium\n\tCustom config location:\n\t~/.config/BraveSoftware/Brave-Origin-Nightly/NativeMessagingHosts/\n\tEnable: Chrome, Chromium, Brave.\n${NC}\n"
        printf "${YELLOW}Please restart brave-origin-browser and keepassxc for the changes to take effect.\n${NC}"
        sleep 5
    fi
}

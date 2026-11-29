#!/bin/bash

# Arma 3 Yolk Entrypoint - entrypoint.sh
# Date: 2026/03/02
# Copyright (C) 2026  David Wolfe (Red-Thirten) and contributors
# Contributors: Aussie Server Hosts (https://aussieserverhosts.com/), Stephen White (SilK)
# 
# This program is free software: you can redistribute it and/or modify
# it under the terms of the GNU Affero General Public License as published
# by the Free Software Foundation, either version 3 of the License, or
# (at your option) any later version.
# 
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
# GNU Affero General Public License for more details.
# 
# You should have received a copy of the GNU Affero General Public License
# along with this program.  If not, see <https://www.gnu.org/licenses/>.

## === CONSTANTS ===
WORKSHOP_DIR="${HOME}/steamapps/workshop"       # Workshop downloads land under force_install_dir (${HOME}), not ~/Steam

GAME_ID=107410                                  # SteamCMD ID for the Arma 3 GAME (not server). Only used for Workshop mod downloads.
SERVER_PARAM_FILE="startup_params_server.txt"   # File name for the auto-generated server par file to be used during startup
HC_PARAM_FILE="startup_params_hc.txt"           # File name for the auto-generated Headless Client par file to be used during startup
EGG_URL='https://github.com/pelican-eggs/games-steamcmd/tree/main/arma/arma3'   # URL for Egg & README (only used as info to legacy users)

# Color Codes
CYAN='\033[0;36m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
NC='\033[0m' # No Color

## === ENVIRONMENT VARS ===
# HOME, STARTUP, STEAM_USER, STEAM_PASS, SERVER_BINARY, MOD_FILE, MODIFICATIONS, SERVERMODS, OPTIONALMODS, UPDATE_SERVER, VALIDATE_SERVER,
# MODS_LOWERCASE, STEAMCMD_APPID, STEAMCMD_BETAID, HC_NUM, SERVER_PASSWORD, HC_HIDE, STEAMCMD_ATTEMPTS, BASIC_CFG_URL,
# PARAM_NOLOGS, PARAM_AUTOINIT, PARAM_FILEPATCHING, PARAM_LOADMISSIONTOMEMORY, PARAM_LIMITFPS

## === GLOBAL VARS ===
# updateAttempt, modifiedStartup, allMods, clientMods

## === DEFINE FUNCTIONS ===

# Takes a directory (string) as input, and recursively makes all files & folders lowercase.
function ModsLowercase {
    echo -e "\tMaking mod ${CYAN}$1${NC} files/folders ${CYAN}lowercase${NC}..."
    # -print0 + read -d '' so names with spaces survive; -depth renames children before their parent folder
    find "./$1" -depth -print0 | while IFS= read -r -d '' SRC; do
        name="${SRC##*/}"
        DST="${SRC%/*}/${name,,}"
        if [[ "${SRC}" != "${DST}" && ! -e "${DST}" ]]; then
            mv -T "${SRC}" "${DST}"
        fi
    done
}

# Removes duplicate items from a semicolon delimited string
function RemoveDuplicates { #[Input: str - Output: printf of new str]
    if [[ -n $1 ]]; then # If nothing to compare, skip to prevent extra semicolon being returned
        echo $1 | sed -e 's/;/\n/g' | sort -u | xargs printf '%s;'
    fi
}

## === ENTRYPOINT START ===

# Wait for the container to fully initialize
sleep 1

# Switch to the container's working directory
cd ${HOME} || exit 1

# Check for old Eggs
if [[ -z ${PARAM_NOLOGS+x} ]]; then # PARAM_NOLOGS was not in the previous version
    echo -e "\n${RED}[STARTUP_ERR]: Please contact your administrator/host for support, and give them the following message:${NC}\n"
    echo -e "\t${CYAN}Your Arma 3 Egg is outdated and no longer supported.${NC}"
    echo -e "\t${CYAN}Please download the latest version at the following link, and install it in your panel:${NC}"
    echo -e "\t${CYAN}${EGG_URL}${NC}\n"
    exit 1
fi

# Collect and parse all specified mods
if [[ -n ${MODIFICATIONS} ]] && [[ ${MODIFICATIONS} != *\; ]]; then # Add manually specified mods to the client-side mods list, while checking for trailing semicolon
    clientMods="${MODIFICATIONS};"
else
    clientMods=${MODIFICATIONS}
fi
if [[ -f ${MOD_FILE} ]] && [[ -n "$(cat ${MOD_FILE} | grep 'Created by Arma 3 Launcher')" ]]; then # If the mod list file exists and is valid, parse and add mods to the client-side mods list
    clientMods+=$(cat ${MOD_FILE} | grep 'id=' | cut -d'=' -f3 | cut -d'"' -f1 | xargs printf '@%s;')
elif [[ -n "${MOD_FILE}" ]]; then # If MOD_FILE is not null, warn user file is missing or invalid
    echo -e "\n${YELLOW}[STARTUP_WARN]: Arma 3 Modlist file \"${CYAN}${MOD_FILE}${YELLOW}\" could not be found, or is invalid!${NC}"
    echo -e "\tEnsure your uploaded modlist's file name matches your Startup Parameter."
    echo -e "\tOnly files exported from an Arma 3 Launcher are permitted."
    if [[ -n "${clientMods}" ]]; then
        echo -e "\t${CYAN}Reverting to the manual mod list...${NC}"
    fi
fi
if [[ -n ${SERVERMODS} ]] && [[ ${SERVERMODS} != *\; ]]; then # Add server mods to the master mods list, while checking for trailing semicolon
    allMods="${SERVERMODS};"
else
    allMods=${SERVERMODS}
fi
if [[ -n ${OPTIONALMODS} ]] && [[ ${OPTIONALMODS} != *\; ]]; then # Add specified optional mods to the mods list, while checking for trailing semicolon
    allMods+="${OPTIONALMODS};"
else
    allMods+=${OPTIONALMODS}
fi
allMods+=$clientMods # Add all client-side mods to the master mod list
clientMods=$(RemoveDuplicates ${clientMods}) # Remove duplicate mods from clientMods, if present
allMods=$(RemoveDuplicates ${allMods}) # Remove duplicate mods from allMods, if present
allMods=$(echo $allMods | sed -e "s/;/ /g") # Convert to space-separated list
workshopIDs=()
for m in $allMods; do # Collect workshop mod IDs (entries like "@123456" or "123456")
    if [[ "$m" =~ ^@?[0-9]+$ ]]; then
        workshopIDs+=("${m#@}")
    fi
done

# Update everything (server and mods), if specified
if [[ ${UPDATE_SERVER} == 1 ]]; then
    # Older versions downloaded mods to ~/Steam/steamapps/workshop. Move it (same filesystem, instant)
    # so SteamCMD keeps its manifest and doesn't re-download every mod.
    if [[ -d "${HOME}/Steam/steamapps/workshop" && ! -e "${WORKSHOP_DIR}" ]]; then
        echo -e "\n${GREEN}[UPDATE]:${NC} Migrating old Workshop downloads to ${CYAN}${WORKSHOP_DIR}${NC}..."
        mkdir -p "$(dirname "${WORKSHOP_DIR}")"
        mv "${HOME}/Steam/steamapps/workshop" "${WORKSHOP_DIR}"
    fi

    if ! /steamcmd.sh \
        --attempts "${STEAMCMD_ATTEMPTS:-1}" \
        --user "${STEAM_USER}" \
        --pass "${STEAM_PASS}" \
        --app-id "${STEAMCMD_APPID}" \
        --beta-id "${STEAMCMD_BETAID:-public}" \
        --add-redist "0" \
        --validate "${VALIDATE_SERVER:-0}" \
        --mods-app-id "${GAME_ID}" \
        -- "${workshopIDs[@]}"; then
        echo -e "\n${YELLOW}[STARTUP_WARN]: SteamCMD did not finish cleanly. Starting with whatever is already downloaded...${NC}"
    fi

    # SteamCMD keeps mods in its own workshop folder (under force_install_dir). Arma needs them as @<id>,
    # so make a fresh hardlink copy each start (no extra disk use) and lowercase the copy, leaving SteamCMD's source untouched.
    if (( ${#workshopIDs[@]} > 0 )); then
        echo -e "\n${GREEN}[UPDATE]:${NC} Linking ${CYAN}${#workshopIDs[@]}${NC} Steam Workshop mod(s) into place..."
        for modID in "${workshopIDs[@]}"; do
            src="${WORKSHOP_DIR}/content/${GAME_ID}/${modID}"
            if [[ ! -d "${src}" ]]; then
                echo -e "\t${YELLOW}Mod ${CYAN}${modID}${YELLOW} was not downloaded. Skipping...${NC}"
                continue
            fi
            rm -rf "@${modID}"
            cp -al "${src}" "@${modID}"
            ModsLowercase "@${modID}"
        done
        echo -e "${GREEN}[UPDATE]:${NC} Steam Workshop mods ${GREEN}ready${NC}!"
    fi
fi

# Sync keys/ so it only trusts the base game, CDLC and currently configured mods
# ponytail: any hand-placed key not shipped inside the server install or a configured mod folder is removed too
mkdir -p keys
find keys -maxdepth 1 -type f -iname "*.bikey" ! -iname "a3.bikey" -delete
# Base game / CDLC keys ship as <folder>/keys/*.bikey in the server root (e.g. vn/keys, gm/keys)
find . -mindepth 3 -maxdepth 3 -type f -iname "*.bikey" -ipath "./*/keys/*" ! -path "./@*" ! -path "./keys/*" -exec cp -f -t keys {} +
for m in $allMods; do
    [[ "$m" =~ ^@?[0-9]+$ ]] && m="@${m#@}" # Workshop IDs live in @<id>
    if [[ -d "$m" ]]; then
        find "$m" -type f -iname "*.bikey" -exec cp -f -t keys {} +
    else
        echo -e "${YELLOW}[STARTUP_WARN]: Mod folder ${CYAN}${m}${YELLOW} not found, no keys copied for it${NC}"
    fi
done
echo -e "\n${GREEN}[STARTUP]:${NC} ${CYAN}$(find keys -maxdepth 1 -type f -iname "*.bikey" | wc -l)${NC} key(s) in ${CYAN}keys/${NC}"

# Check if specified server binary exists.
if [[ ! -f ${SERVER_BINARY} ]]; then
    echo -e "\n${RED}[STARTUP_ERR]: Specified Arma 3 server binary could not be found in $(pwd)!${NC}"
    echo -e "${YELLOW}Please do the following to resolve this issue:${NC}"
    echo -e "\t${CYAN}- Double check your \"Server Binary\" Startup Variable is correct.${NC}"
    echo -e "\t${CYAN}- Ensure your server has properly installed/updated without errors (reinstalling/updating again may help).${NC}"
    echo -e "\t${CYAN}- Use the File Manager to check that your specified server binary file is not missing from $(pwd).${NC}\n"
    exit 1
fi

# Make mods lowercase, if specified
if [[ ${MODS_LOWERCASE} == "1" ]]; then
    for modDir in $allMods; do
        ModsLowercase $modDir
    done
fi

# Define the log file path with a timestamp
logFile="${HOME}/.local/share/Arma 3/rpt/arma3server_$(date '+%m_%d_%Y_%H%M%S').rpt"
# Ensure the logs directory exists
mkdir -p "${HOME}/.local/share/Arma 3/rpt"

# Check if basic.cfg exists, and download if not (Arma really doesn't like it missing for some reason)
if [[ ! -f basic.cfg ]]; then
    echo -e "\n${YELLOW}[STARTUP_WARN]: Basic Network Configuration file \"${CYAN}basic.cfg${YELLOW}\" is missing!${NC}"
    echo -e "\t${YELLOW}Downloading default file for use instead...${NC}"
    curl -sSL ${BASIC_URL} -o ./basic.cfg
fi

# Setup NSS Wrapper for use ($NSS_WRAPPER_PASSWD and $NSS_WRAPPER_GROUP have been set by the Dockerfile)
export USER_ID=$(id -u)
export GROUP_ID=$(id -g)
envsubst < /passwd.template > ${NSS_WRAPPER_PASSWD}

if [[ ${SERVER_BINARY} == *"x64"* ]]; then # Check which libnss-wrapper architecture to run, based off the server binary name
    export LD_PRELOAD=/usr/lib/x86_64-linux-gnu/libnss_wrapper.so
else
    export LD_PRELOAD=/usr/lib/i386-linux-gnu/libnss_wrapper.so
fi

# Create server startup parameters config file
cat > ${SERVER_PARAM_FILE} << EOF
// ********************************************************************
// *                                                                  *
// *    Server Startup Parameters Config File                         *
// *                                                                  *
// *    This file is automatically generated by the panel.            *
// *    Do not edit this file. Any changes made will be discarded!    *
// *                                                                  *
// ********************************************************************
-name=server
-ip=0.0.0.0
-port=${SERVER_PORT}
-cfg=basic.cfg
-config=server.cfg
-mod=${clientMods}
-serverMod=${SERVERMODS}
$( [[ "$PARAM_LOADMISSIONTOMEMORY" == "1" ]] && echo "-loadMissionToMemory" )
$( [[ "$PARAM_AUTOINIT" == "1" ]] && echo "-autoInit" )
$( [[ "$PARAM_FILEPATCHING" == "1" ]] && echo "-filePatching" )
-limitFPS=${PARAM_LIMITFPS}
$( [[ "$PARAM_NOLOGS" == "1" ]] && echo "-noLogs" )
EOF

# Create HC startup parameters config file
cat > ${HC_PARAM_FILE} << EOF
// ********************************************************************
// *                                                                  *
// *    Headless Client Startup Parameters Config File                *
// *                                                                  *
// *    This file is automatically generated by the panel.            *
// *    Do not edit this file. Any changes made will be discarded!    *
// *                                                                  *
// ********************************************************************
-client
-ip=127.0.0.1
-port=${SERVER_PORT}
-password=${SERVER_PASSWORD}
-mod=${clientMods}
$( [[ "$PARAM_FILEPATCHING" == "1" ]] && echo "-filePatching" )
-limitFPS=${PARAM_LIMITFPS}
EOF

# Start Headless Clients if applicable
if [[ ${HC_NUM} > 0 ]]; then
    echo -e "\n${GREEN}[STARTUP]:${NC} Starting ${CYAN}${HC_NUM}${NC} Headless Client(s)."
    for i in $(seq ${HC_NUM}); do
        if [[ ${HC_HIDE} == "1" ]]; then
            ./${SERVER_BINARY} -par=${HC_PARAM_FILE} > /dev/null 2>&1 &
        else
            ./${SERVER_BINARY} -par=${HC_PARAM_FILE} &
        fi
        echo -e "${GREEN}[STARTUP]:${CYAN} Headless Client $i${NC} launched."
    done
fi

# Replace Startup Command variables
modifiedStartup=`eval echo $(echo ${STARTUP} | sed -e 's/{{/${/g' -e 's/}}/}/g')`
# Convert PAR file to single-line string
serverParams=$(sed '/^\/\//d' ${SERVER_PARAM_FILE} | tr '\n' ' ' | tr -s ' ')

# Start the Server
echo -e "\n${GREEN}[STARTUP]:${NC} Starting server with the following startup parameters:"
echo -e "${CYAN}${modifiedStartup/-par=${SERVER_PARAM_FILE}/$serverParams}${NC}\n"
if [[ "$PARAM_NOLOGS" == "1" ]]; then
    ${modifiedStartup}
else
    ${modifiedStartup} 2>&1 | tee -a "$logFile"
fi

# Check server exit code for errors
exitCode=$?
if [[ $exitCode -ne 0 && $exitCode -ne 130 ]]; then # Exit code 130 is SIGTERM
    echo -e "\n${RED}[SERVER_ERR]: The server exited unexpectedly with code ${exitCode}!${NC}\n"
    exit 1
fi
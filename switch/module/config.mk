#----------------------------- User configuration -----------------------------

# Common settings
#------------------------

# How you're loading your module. Used to determine how to find the target module. (AsRtld/Module/Kip)
LOAD_KIND := Module

# Program you're targetting. Used to determine where to deploy your files.
PROGRAM_ID := 01006f8002326000

# Optional path to copy the final ELF to, for convenience.
ELF_EXTRACT :=

# Python command to use. Must be Python 3.4+.
PYTHON := python

# JSON to use to make .npdm
NPDM_JSON := application.json

# Additional C/C++ flags to use.
C_FLAGS := 
# Luau (source/luau) without C++ exceptions: its errors longjmp. Built from a folder without spaces (make can't do them).
CXX_FLAGS := -Wno-error=non-c-typedef-for-linkage -Wno-non-c-typedef-for-linkage -Wno-error \
    -DLUA_USE_LONGJMP=1 -fno-threadsafe-statics \
    -I$(PWD)/source/luau/VM/include -I$(PWD)/source/luau/Common/include -I$(PWD)/source/luau/Compiler/include

# AsRtld settings
#------------------------

# Path to the SD card. Used to mount and deploy files on SD, likely with hekate UMS.
MOUNT_PATH := /mnt/k

# Module settings
#------------------------

# Settings for deploying over FTP. Used by the deploy-ftp.py script.
FTP_IP := 192.168.0.235
FTP_PORT := 5000
FTP_USERNAME := anonymous
FTP_PASSWORD :=

# Settings for deploying to Ryu. Used by the deploy-ryu.sh script.
RYU_PATH := /mnt/c/Users/shado/AppData/Roaming/Ryujinx

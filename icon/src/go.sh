#!/bin/zsh
# go.sh [SAMPLES]: draws ../light.png, ../dark.png and ../tinted.png from nothing (about 20 minutes at 1000 samples). Needs clang++ and
# a Python with numpy, scipy and Pillow (PY=...). The app's build does not need it.
# The button is a low lens of yellow glass on a white enamel bowl; the minus is enamelled on the bowl. The window above the screen passes
# through the lens and gathers low on the bowl: that is the pale pool of macOS's own minimise button; the two crescents are the windows
# mirrored in its shoulder. Colours and the minus (0.559 x 0.134 of the disc) are measured on AppKit's own pixels of the button.
cd ${0:A:h}; mkdir -p buf; clang++ -O3 -ffast-math -std=c++17 bead.cpp -o bead || exit 1
W=1024 N=${1:-1000} ./t.sh final db=.035 dens=.75 dg=.81 sky=1.3 barr=.42 barg=.055 lowk=.8 h=180 cr=408 uz=0 wx=.3 key=10 ke=.88 ks=.11 dome=110 rc=60 bw=.465 bh=.112 ah=18 ab=14 lowp=4 pol=1.5
${PY:-python3} pack.py button.icon final 1.3 && mv button.icon/Assets/*.png .. && rm -rf button.icon buf bead __pycache__

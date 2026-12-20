#!/bin/zsh
# t.sh NAME [key=value...]: a draft trace, light (-l) and dark (-d), over the base parameters
cd ${0:A:h}; n=$1; shift; for m in l:.66 d:.009; do ./bead buf/$n-${m%%:*}.f32 ${W:-256} ${N:-300} h=200 dome=160 rc=160 cr=407 bowl=120 front=.97 cwhite=.97 core=12 cz=14 az=0 ah=8 ab=5 uz=.35 bw=.447 bh=.107 plate=${m#*:} "$@"; done

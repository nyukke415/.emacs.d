# %lastUpdate%

# output-setttings ################
# set terminal postscript eps enhanced color # color
# set terminal postscript eps # monochrome
# set terminal png
# set terminal pngcairo
set terminal pdfcairo enhanced
set out "%file-without-ext%.pdf"
# set datafile separator "&"

# dark theme ################
# set object 1 rect behind from screen -0.1,-0.1 to screen 1,1.1 fc rgb "#333631" fillstyle solid 1.0
# set grid lc rgb "white" lt 2
# set border lc rgb "white"
# set key tc rgb "white"
# set xlabel "xlabel" tc rgb "white"
# set ylabel "ylabel" tc rgb "white" offset 1, 0
# set size ratio 2.0/(1.0 + sqrt(5.0))
# set palette rgbformulae 22, 13, -31

# Miscellaneous-settings ################
# set multiplot layout 1,3
set samples 500
# unset border
set zeroaxis ls -1
set grid xtics ytics mxtics mytics
# set y2tics nomirror # When use y2tics
set key right bottom

# 3D-graph-settings ################
# set isosample 100
# set hidden3d

# 2D-graph-settings ################
# set xrange [:]
# set yrange [:]
# set xtics axis # -10, 2, 10
# set ytics axis # -10, 2, 10
# set mxtics 2
# set mytics 2
# set logscale y

# title ################
set title font ',20'
# set title ""
# set label 11 center at graph 0.5,char 1 "Experimental result" font ",20"
# set bmargin 5
set xlabel "x label"
set ylabel "y label"

# plot '' every :::0::0 using 1:2 axes x1y1 with lp  \
#      title "" lw 3 ps 0.7

cursor-position
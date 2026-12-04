# -*- coding: utf-8 -*-
# %lastUpdate%

require 'gnuplot'

Gnuplot.open{ |gp|
  Gnuplot::Plot.new(gp){ |plot|
    # output-settings ################
    # plot.terminal("postscript eps enhanced color")
    # plot.terminal("postscript eps")
    # plot.terminal("png")
    # plot.terminal("pngcairo")
    plot.terminal("pdfcairo")
    plot.output("%file-without-ext%.pdf")
    # plot.datafile("separator '&'")

    # Miscellaneous-settings ################
    # plot.multiplot("layout 1,3")
    plot.samples("500")
    # plot.unset("border")
    plot.zeroaxis("ls -1")
    plot.grid("xtics ytics mxtics mytics")
    # plot.y2tics("nomirror")
    plot.key("right bottom")

    # dark theme ################
    # plot.object("1 rect behind from screen -0.1,-0.1 to screen 1,1.1 fc rgb '#333631' fillstyle solid 1.0")
    # plot.grid("lc rgb 'white' lt 2")
    # plot.border("lc rgb 'white'")
    # plot.key("tc rgb 'white'")
    # plot.xlabel("'xlabel' tc rgb 'white'")
    # plot.ylabel("'ylabel' tc rgb 'white' offset 1, 0")
    # plot.size("ratio 2.0/(1.0 + sqrt(5.0))")
    # plot.palette("rgbformulae 22, 13, -31")

    # 2D-graph-settings ################
    # plot.xrange("[:]")
    # plot.yrange("[:]")
    # plot.xtics("axis")  # -10, 2, 10
    # plot.ytics("axis")  # -10, 2, 10
    # plot.mxtics("2")
    # plot.mytics("2")
    # plot.logscale("y")

    # 3D-graph-settings ################
    # plot.isosample("100")
    # plot.hidden3d

    # label ################
    plot.set("title font ',20'")
    plot.title("")
    # plot.bmargin("5")
    plot.xlabel("x label")
    plot.ylabel("y label")

    plot.data << Gnuplot::DataSet.new("cursor-position")
    # plot.data << Gnuplot::DataSet.new([a[0], a[1]]){ |ds|
    #   ds.with = "lp"
    # }
  }
}

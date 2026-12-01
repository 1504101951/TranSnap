#ifndef RUNNER_OVERLAY_MORPH_H_
#define RUNNER_OVERLAY_MORPH_H_

namespace overlay_morph {

struct Frame {
  double left;
  double top;
  double width;
  double height;
};

struct Morph {
  Frame from;
  Frame to;
};

double Duration(const Morph& morph);

Frame At(const Morph& morph, double elapsed_ms);

}

#endif

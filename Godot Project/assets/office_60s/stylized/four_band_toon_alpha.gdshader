shader_type spatial;
render_mode cull_disabled, specular_disabled, depth_prepass_alpha;

#define FOUR_BAND_TEXTURE_ALPHA
#include "res://assets/office_60s/stylized/four_band_toon_core.gdshaderinc"

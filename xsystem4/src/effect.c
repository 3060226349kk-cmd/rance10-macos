/* Copyright (C) 2019 Nunuhara Cabbage <nunuhara@haniwa.technology>
 *
 * This program is free software; you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation; either version 2 of the License, or
 * (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 * GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License
 * along with this program; if not, see <http://gnu.org/licenses/>.
 */

#include <stdlib.h>
#include <math.h>
#include <SDL.h>
#include "effect.h"
#include "gfx/gfx.h"
#include "system4.h"
#include "xsystem4.h"

const char *effect_names[NR_EFFECTS] = {
	[EFFECT_CROSSFADE]              = "EFFECT_CROSSFADE",
	[EFFECT_FADEOUT]                = "EFFECT_FADEOUT",
	[EFFECT_FADEIN]                 = "EFFECT_FADEIN",
	[EFFECT_WHITEOUT]               = "EFFECT_WHITEOUT",
	[EFFECT_WHITEIN]                = "EFFECT_WHITEIN",
	[EFFECT_CROSSFADE_MOSAIC]       = "EFFECT_CROSSFADE_MOSAIC",
	[EFFECT_BLIND_DOWN]             = "EFFECT_BLIND_DOWN",
	[EFFECT_BLIND_LR]               = "EFFECT_BLIND_LR",
	[EFFECT_BLIND_DOWN_LR]          = "EFFECT_BLIND_DOWN_LR",
	[EFFECT_ZOOM_BLEND_BLUR]        = "EFFECT_ZOOM_BLEND_BLUR",
	[EFFECT_LINEAR_BLUR]            = "EFFECT_LINEAR_BLUR",
	[EFFECT_UP_DOWN_CROSSFADE]      = "EFFECT_UP_DOWN_CROSSFADE",
	[EFFECT_DOWN_UP_CROSSFADE]      = "EFFECT_DOWN_UP_CROSSFADE",
	[EFFECT_PENTAGRAM_IN_OUT]       = "EFFECT_PENTAGRAM_IN_OUT",
	[EFFECT_PENTAGRAM_OUT_IN]       = "EFFECT_PENTAGRAM_OUT_IN",
	[EFFECT_HEXAGRAM_IN_OUT]        = "EFFECT_HEXAGRAM_IN_OUT",
	[EFFECT_HEXAGRAM_OUT_IN]        = "EFFECT_HEXAGRAM_OUT_IN",
	[EFFECT_AMAP_CROSSFADE]         = "EFFECT_AMAP_CROSSFADE",
	[EFFECT_VERTICAL_BAR_BLUR]      = "EFFECT_VERTICAL_BAR_BLUR",
	[EFFECT_ROTATE_OUT]             = "EFFECT_ROTATE_OUT",
	[EFFECT_ROTATE_IN]              = "EFFECT_ROTATE_IN",
	[EFFECT_ROTATE_OUT_CW]          = "EFFECT_ROTATE_OUT_CW",
	[EFFECT_ROTATE_IN_CW]           = "EFFECT_ROTATE_IN_CW",
	[EFFECT_BLOCK_DISSOLVE]         = "EFFECT_BLOCK_DISSOLVE",
	[EFFECT_POLYGON_ROTATE_Y]       = "EFFECT_POLYGON_ROTATE_Y",
	[EFFECT_POLYGON_ROTATE_Y_CW]    = "EFFECT_POLYGON_ROTATE_Y_CW",
	[EFFECT_OSCILLATE]              = "EFFECT_OSCILLATE",
	[EFFECT_POLYGON_ROTATE_X_CW]    = "EFFECT_POLYGON_ROTATE_X_CW",
	[EFFECT_POLYGON_ROTATE_X]       = "EFFECT_POLYGON_ROTATE_X",
	[EFFECT_ROTATE_ZOOM_BLEND_BLUR] = "EFFECT_ROTATE_ZOOM_BLEND_BLUR",
	[EFFECT_ZIGZAG_CROSSFADE]       = "EFFECT_ZIGZAG_CROSSFADE",
	[EFFECT_TV_SWITCH_OFF]          = "EFFECT_TV_SWITCH_OFF",
	[EFFECT_TV_SWITCH_ON]           = "EFFECT_TV_SWITCH_ON",
	[EFFECT_POLYGON_EXPLOSION]      = "EFFECT_POLYGON_EXPLOSION",
	[EFFECT_NOISE_CROSSFADE]        = "EFFECT_NOISE_CROSSFADE",
	[EFFECT_TURN_PAGE]              = "EFFECT_TURN_PAGE",
	[EFFECT_SEPIA_NOISE_CROSSFADE]  = "EFFECT_SEPIA_NOISE_CROSSFADE",
	[EFFECT_CRUMPLED_PAPER_PULL]    = "EFFECT_CRUMPLED_PAPER_PULL",
	[EFFECT_HORIZONTAL_ZIGZAG]      = "EFFECT_HORIZONTAL_ZIGZAG",
	[EFFECT_LINEAR_BLUR_HD]         = "EFFECT_LINEAR_BLUR_HD",
	[EFFECT_VERTICAL_BAR_BLUR_HD]   = "EFFECT_VERTICAL_BAR_BLUR_HD",
	[EFFECT_AMAP_CROSSFADE2]        = "EFFECT_AMAP_CROSSFADE2",
	[EFFECT_ZOOM_LR]                = "EFFECT_ZOOM_LR",
	[EFFECT_ZOOM_RL]                = "EFFECT_ZOOM_RL",
	[EFFECT_CROSSFADE_LR]           = "EFFECT_CROSSFADE_LR",
	[EFFECT_CROSSFADE_RL]           = "EFFECT_CROSSFADE_RL",
	[EFFECT_PIXEL_EXPLOSION]        = "EFFECT_PIXEL_EXPLOSION",
	[EFFECT_ZOOM_IN_CROSSFADE]      = "EFFECT_ZOOM_IN_CROSSFADE",
	[EFFECT_PIXEL_DROP]             = "EFFECT_PIXEL_DROP",
	[EFFECT_BLUR_FADEOUT]           = "EFFECT_BLUR_FADEOUT",
	[EFFECT_BLUR_CROSSFADE]         = "EFFECT_BLUR_CROSSFADE",
	[EFFECT_2ROT_ZOOM_BLEND_BLUR]   = "EFFECT_2ROT_ZOOM_BLEND_BLUR",
	[EFFECT_VWAVE_SCROLL_CROSSFADE] = "EFFECT_VWAVE_SCROLL_CROSSFADE",
	[EFFECT_VWAVE_CROSSFADE]        = "EFFECT_VWAVE_CROSSFADE",
};

struct effect_shader {
	Shader s;
	GLint old;
	GLint resolution;
	GLint progress;
	GLint frag_scale;
	const char *f_path;
};

struct effect_data {
	Texture *dst;
	Texture *old;
	Texture *new;
	float progress;
	int frag_scale;
};

static struct {
	bool on;
	int type;
	Texture old;
	Texture view;
} effect = {0};

static void prepare_effect_shader(struct gfx_render_job *job, void *data)
{
	struct effect_shader *s = (struct effect_shader*)job->shader;
	struct effect_data *d = (struct effect_data*)data;

	// set uniforms
	glActiveTexture(GL_TEXTURE1);
	glBindTexture(GL_TEXTURE_2D, d->old->handle);
	glUniform1i(s->old, 1);

	glUniform2f(s->resolution, TEX_LW(d->dst), TEX_LH(d->dst));
	glUniform1f(s->progress, d->progress);
	// gl_FragCoord is in physical pixels; shaders that use it divide by this
	glUniform1f(s->frag_scale, d->frag_scale > 0 ? (float)d->frag_scale : 1.0f);
}

static void load_effect_shader(struct effect_shader *s)
{
	gfx_load_shader(&s->s, "shaders/render.v.glsl", s->f_path);
	s->old = glGetUniformLocation(s->s.program, "old");
	s->resolution = glGetUniformLocation(s->s.program, "resolution");
	s->progress = glGetUniformLocation(s->s.program, "progress");
	s->frag_scale = glGetUniformLocation(s->s.program, "frag_scale");
	s->s.prepare = prepare_effect_shader;
}

static void render_effect_shader(struct effect_shader *shader, Texture *dst, Texture *old, Texture *new, float progress)
{
	gfx_remap_texture(dst);
	gfx_remap_texture(old);
	gfx_remap_texture(new);
	if (!dst->handle || !old->handle || !new->handle)
		return;
	if (!shader->s.program)
		load_effect_shader(shader);
	struct effect_data data = { .dst = dst, .old = old, .new = new, .progress = progress, .frag_scale = TEX_SS(dst) };
	mat4 world_transform = WORLD_TRANSFORM(TEX_LW(dst), TEX_LH(dst), 0, 0);
	mat4 wv_transform = WV_TRANSFORM(TEX_LW(dst), TEX_LH(dst));
	struct gfx_render_job job = {
		.shader = &shader->s,
		.shape = GFX_RECTANGLE,
		.texture = new->handle,
		.world_transform = world_transform[0],
		.view_transform = wv_transform[0],
		.data = &data
	};
	GLuint fbo = gfx_set_framebuffer(GL_DRAW_FRAMEBUFFER, dst, 0, 0,
			dst->w, dst->h);
	gfx_render(&job);
	glActiveTexture(GL_TEXTURE0);
	gfx_reset_framebuffer(GL_DRAW_FRAMEBUFFER, fbo);
}

#define EFFECT_SHADER(path) { .s = { .prepare = prepare_effect_shader }, .f_path = path}
static struct effect_shader crossfade_shader = EFFECT_SHADER("shaders/effects/crossfade.f.glsl");
static struct effect_shader crossfade_lr_shader = EFFECT_SHADER("shaders/effects/crossfade_lr.f.glsl");
static struct effect_shader crossfade_up_down_shader = EFFECT_SHADER("shaders/effects/crossfade_up_down.f.glsl");
static struct effect_shader crossfade_down_up_shader = EFFECT_SHADER("shaders/effects/crossfade_down_up.f.glsl");
static struct effect_shader mosaic_shader = EFFECT_SHADER("shaders/effects/mosaic.f.glsl");
static struct effect_shader blind_down_shader = EFFECT_SHADER("shaders/effects/blind_down.f.glsl");
static struct effect_shader blind_lr_shader = EFFECT_SHADER("shaders/effects/blind_lr.f.glsl");
static struct effect_shader linear_blur_shader = EFFECT_SHADER("shaders/effects/linear_blur.f.glsl");
static struct effect_shader zigzag_crossfade_shader = EFFECT_SHADER("shaders/effects/zigzag_crossfade.f.glsl");
static struct effect_shader noise_crossfade_shader = EFFECT_SHADER("shaders/effects/noise_crossfade.f.glsl");
static struct effect_shader turn_page_shader = EFFECT_SHADER("shaders/effects/turn_page.f.glsl");
static struct effect_shader sepia_noise_crossfade_shader = EFFECT_SHADER("shaders/effects/sepia_noise_crossfade.f.glsl");
static struct effect_shader blur_fadeout_shader = EFFECT_SHADER("shaders/effects/blur_fadeout.f.glsl");
static struct effect_shader blur_crossfade_shader = EFFECT_SHADER("shaders/effects/blur_crossfade.f.glsl");
static struct effect_shader vwave_scroll_crossfade_shader = EFFECT_SHADER("shaders/effects/vwave_scroll_crossfade.f.glsl");
static struct effect_shader vwave_crossfade_shader = EFFECT_SHADER("shaders/effects/vwave_crossfade.f.glsl");

static struct effect_shader *effect_shaders[NR_EFFECTS] = {
	[EFFECT_CROSSFADE] = &crossfade_shader,
	[EFFECT_CROSSFADE_LR] = &crossfade_lr_shader,
	[EFFECT_UP_DOWN_CROSSFADE] = &crossfade_up_down_shader,
	[EFFECT_DOWN_UP_CROSSFADE] = &crossfade_down_up_shader,
	[EFFECT_CROSSFADE_MOSAIC] = &mosaic_shader,
	[EFFECT_BLIND_DOWN] = &blind_down_shader,
	[EFFECT_BLIND_LR] = &blind_lr_shader,
	[EFFECT_LINEAR_BLUR] = &linear_blur_shader,
	[EFFECT_ZIGZAG_CROSSFADE] = &zigzag_crossfade_shader,
	[EFFECT_NOISE_CROSSFADE] = &noise_crossfade_shader,
	[EFFECT_TURN_PAGE] = &turn_page_shader,
	[EFFECT_SEPIA_NOISE_CROSSFADE] = &sepia_noise_crossfade_shader,
	[EFFECT_BLUR_FADEOUT] = &blur_fadeout_shader,
	[EFFECT_BLUR_CROSSFADE] = &blur_crossfade_shader,
	[EFFECT_VWAVE_SCROLL_CROSSFADE] = &vwave_scroll_crossfade_shader,
	[EFFECT_VWAVE_CROSSFADE] = &vwave_crossfade_shader,
};

static void effect_fadeout(Texture *dst, Texture *old, Texture *new, float rate)
{
	gfx_copy_bright(dst, 0, 0, old, 0, 0, TEX_LW(old), TEX_LH(old), (1.0f - rate) * 255);
}

static void effect_fadein(Texture *dst, Texture *old, Texture *new, float rate)
{
	gfx_copy_bright(dst, 0, 0, new, 0, 0, TEX_LW(new), TEX_LH(new), rate * 255);
}

static void effect_whiteout(Texture *dst, Texture *old, Texture *new, float rate)
{
	gfx_fill(dst, 0, 0, TEX_LW(dst), TEX_LH(dst), 255, 255, 255);
	gfx_blend(dst, 0, 0, old, 0, 0, TEX_LW(dst), TEX_LH(dst), (1.0f - rate) * 255);
}

static void effect_whitein(Texture *dst, Texture *old, Texture *new, float rate)
{
	gfx_fill(dst, 0, 0, TEX_LW(dst), TEX_LH(dst), 255, 255, 255);
	gfx_blend(dst, 0, 0, new, 0, 0, TEX_LW(dst), TEX_LH(dst), rate * 255);
}

static void effect_rotate_out(Texture *dst, Texture *old, Texture *new, float rate)
{
	gfx_fill(dst, 0, 0, TEX_LW(dst), TEX_LH(dst), 0, 0, 0);
	gfx_copy_rot_zoom(dst, old, 0, 0, TEX_LW(old), TEX_LH(old), rate * 360, 1.f - rate);
}

static void effect_zoom_lr(Texture *dst, Texture *old, Texture *new, float rate)
{
	unsigned x_pos = roundf(TEX_LW(dst) * rate);
	gfx_copy_stretch(dst, x_pos, 0, TEX_LW(dst)-x_pos, TEX_LH(dst), old, 0, 0, TEX_LW(old), TEX_LH(old));
	gfx_copy_stretch(dst, 0, 0, x_pos, TEX_LH(dst), new, 0, 0, TEX_LW(new), TEX_LH(new));
}

static void effect_zoom_rl(Texture *dst, Texture *old, Texture *new, float rate)
{
	unsigned x_pos = TEX_LW(dst) - roundf(TEX_LW(dst) * rate);
	gfx_copy_stretch(dst, x_pos, 0, TEX_LW(dst)-x_pos, TEX_LH(dst), new, 0, 0, TEX_LW(new), TEX_LH(new));
	gfx_copy_stretch(dst, 0, 0, x_pos, TEX_LH(dst), old, 0, 0, TEX_LW(old), TEX_LH(old));
}

static void effect_oscillate(Texture *dst, Texture *old, Texture *new, float rate)
{
	int rx = TEX_LW(dst) / 10;
	int ry = TEX_LH(dst) / 10;
	int delta_x = rx > 0 ? (int)((rand() % rx - (TEX_LW(dst) / 20)) * (1.0f - rate)) : 0;
	int delta_y = ry > 0 ? (int)((rand() % ry - (TEX_LH(dst) / 20)) * (1.0f - rate)) : 0;

	gfx_copy(dst, 0, 0, old, 0, 0, TEX_LW(dst), TEX_LH(dst));
	gfx_copy(dst, delta_x, delta_y, new, 0, 0, TEX_LW(dst), TEX_LH(dst));
}

static void effect_tv_switch(Texture *dst, Texture *src, float rate)
{
	gfx_fill(dst, 0, 0, TEX_LW(dst), TEX_LH(dst), 0, 0, 0);
	if (rate < 0.5f) {
		int h = max(1, (int)(TEX_LH(dst) * (1.0f - rate * 2.0f)));
		gfx_copy_stretch(dst, 0, TEX_LH(dst) * rate, TEX_LW(dst), h,
				 src, 0, 0, TEX_LW(src), TEX_LH(src));
	} else {
		rate -= 0.5f;
		int w = TEX_LW(dst) * (1.0f - rate * 2.0f);
		gfx_copy_stretch(dst, TEX_LW(dst) * rate, TEX_LH(dst) / 2, w, 1,
				 src, 0, 0, TEX_LW(src), TEX_LH(src));
	}
}

static void effect_tv_switch_off(Texture *dst, Texture *old, Texture *new, float rate)
{
	effect_tv_switch(dst, old, rate);
}

static void effect_tv_switch_on(Texture *dst, Texture *old, Texture *new, float rate)
{
	effect_tv_switch(dst, new, 1.0f - rate);
}

static void effect_zoom_in_crossfade(Texture *dst, Texture *old, Texture *new, float rate)
{
	float scale = 1.0f + powf(rate, 4.0f) * 16.0f;
	int w = roundf(TEX_LW(dst) * scale);
	int h = roundf(TEX_LH(dst) * scale);
	int x = -((w - TEX_LW(dst))/2);
	int y = -((h - TEX_LH(dst))/2);
	int a = (1.0f - rate) * 255;

	gfx_copy(dst, 0, 0, new, 0, 0, TEX_LW(dst), TEX_LH(dst));
	gfx_copy_stretch_blend(dst, x, y, w, h, old, 0, 0, TEX_LW(dst), TEX_LH(dst), a);
}

typedef void (*effect_fun)(Texture *dst, Texture *old, Texture *new, float rate);
static effect_fun effect_functions[NR_EFFECTS] = {
	[EFFECT_FADEOUT]           = effect_fadeout,
	[EFFECT_FADEIN]            = effect_fadein,
	[EFFECT_WHITEOUT]          = effect_whiteout,
	[EFFECT_WHITEIN]           = effect_whitein,
	[EFFECT_ROTATE_OUT]        = effect_rotate_out,
	[EFFECT_OSCILLATE]         = effect_oscillate,
	[EFFECT_TV_SWITCH_OFF]     = effect_tv_switch_off,
	[EFFECT_TV_SWITCH_ON]      = effect_tv_switch_on,
	[EFFECT_ZOOM_LR]           = effect_zoom_lr,
	[EFFECT_ZOOM_RL]           = effect_zoom_rl,
	[EFFECT_ZOOM_IN_CROSSFADE] = effect_zoom_in_crossfade,
};

static bool effect_reset_registered = false;

#ifdef ALICEHUB_IOS
void effect_end_session(void)
{
	effect_fini();
	for (int i = 0; i < NR_EFFECTS; i++) {
		if (effect_shaders[i])
			effect_shaders[i]->s.program = 0;
	}
	effect_reset_registered = false;
}
#endif

static void effect_on_gl_reset(void *user)
{
	(void)user;
	for (int i = 0; i < NR_EFFECTS; i++) {
		if (effect_shaders[i])
			effect_shaders[i]->s.program = 0;
	}
	gfx_remap_texture(&effect.old);
	gfx_remap_texture(&effect.view);
}

static void ensure_effect_reset_registered(void)
{
	if (!effect_reset_registered) {
		gfx_register_reset_callback(effect_on_gl_reset, NULL);
		effect_reset_registered = true;
	}
}

void effect_update_texture(int type, Texture *dst, Texture *old, Texture *new, float rate)
{
	if (type <= 0 || type >= NR_EFFECTS) {
		WARNING("Invalid or unknown effect: %d", type);
		return;
	}
	ensure_effect_reset_registered();
	if (effect_functions[type]) {
		effect_functions[type](dst, old, new, rate);
	} else {
		struct effect_shader *s = effect_shaders[type];
		if (!s) {
			if (effect_names[type])
				WARNING("Unimplemented effect: %s", effect_names[type]);
			else
				WARNING("Unimplemented effect: %d", type);
			s = effect_shaders[EFFECT_BLUR_CROSSFADE];
		}
		if (!s->s.program)
			load_effect_shader(s);
		render_effect_shader(s, dst, old, new, rate);
	}
}

int effect_init(enum effect type)
{
	if (type <= 0 || type >= NR_EFFECTS) {
		WARNING("Invalid or unknown effect: %d", type);
		return 0;
	}
	ensure_effect_reset_registered();

	if (effect_functions[type]) {
		// nothing to do
	}
	else {
		struct effect_shader *s = effect_shaders[type];
		if (!s) {
			if (effect_names[type])
				WARNING("Unimplemented effect: %s", effect_names[type]);
			else
				WARNING("Unimplemented effect: %d", type);
			type = EFFECT_BLUR_CROSSFADE;
			s = effect_shaders[type];
		}
		// load shader lazily
		if (!s->s.program) {
			load_effect_shader(s);
		}
	}

	effect.on = true;
	effect.type = type;
	gfx_delete_texture(&effect.old);
	gfx_delete_texture(&effect.view);
	gfx_copy_main_surface(&effect.old);
	gfx_copy_main_surface(&effect.view);
	gfx_set_view(&effect.view);
	return 1;
}

int effect_update(float rate)
{
	if (!effect.on) {
		return 0;
	}

	if (effect_functions[effect.type]) {
		effect_functions[effect.type](&effect.view, &effect.old, gfx_main_surface(), rate);
	} else {
		render_effect_shader(effect_shaders[effect.type], &effect.view, &effect.old, gfx_main_surface(), rate);
	}

	gfx_swap();
	gfx_mark_frame_presented();
	return 1;
}

int effect_fini(void)
{
	effect.on = false;
	gfx_reset_view();
	gfx_delete_texture(&effect.old);
	gfx_delete_texture(&effect.view);
	return 1;
}

#pragma once
/// Swift 那边写的（Sources/Bridge）。还回来的都是一段 JSON，用完要 free。
void cw_start(const char *content, const char *book);
char *cw_worlds(void);
char *cw_world(const char *world);
char *cw_name(const char *world, const char *id, const char *color, int waking, int again);
char *cw_color(const char *hex, int again);
void cw_opened(const char *world, const char *id);
char *cw_colors(void);
char *cw_life_open(const char *world, const char *seen);
void cw_life_close(void);
int cw_life_step(float dt, float *out, int room);
void cw_life_poke(const char *id, int waking);
void cw_life_size(float width, float height);
int cw_life_touch(int kind, int finger, float x, float y, double time);
char *cw_play_next(void);
int cw_play_tap(const char *id);
void cw_play_tell(int what);
void cw_play_paint(const char *id, const char *color, const char *used);
int cw_play_acts(const char *id);
char *cw_unlocked(void);
void cw_play_serve(const char *color);
void cw_play_feed(const char *food, const char *who);
int cw_play_call(float x, float y);
char *cw_report(int awake);
void cw_choose(const char *chinese, int silent);
void cw_unlock_all(void);
void cw_forget(void);
float *cw_puff(const float *mask, float size, float skip, int *count);

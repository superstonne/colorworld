#pragma once
/// Swift 那边写的（Sources/Bridge）。给一个文件夹，还回一段 JSON，用完要 free。
char *cw_world(const char *folder, const char *world);
/// 画板上的几盒颜色。
char *cw_colors(void);

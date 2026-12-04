/* SPDX-License-Identifier: GPL-2.0-only WITH Linux-syscall-note */
#ifndef CIDIGITAL_NPU_TILE_IOCTL_H
#define CIDIGITAL_NPU_TILE_IOCTL_H

#include <linux/ioctl.h>
#include <linux/types.h>

#define NPU_TILE_MAX_K 4096
#define NPU_TILE_BEAT_BYTES 8
#define NPU_TILE_REPLY_BYTES 68

struct npu_tile_job {
	__aligned_u64 input;
	__aligned_u64 output;
	__u32 k;
	__u32 reserved;
};

#define NPU_TILE_RUN _IOW('N', 0x20, struct npu_tile_job)

#endif

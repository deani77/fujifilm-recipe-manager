#pragma once
#include <stdint.h>
#include <stddef.h>
uint32_t fr_lock(const uint16_t *path, void **handle);
void fr_unlock(void *handle);
uint32_t fr_backup(const uint16_t *path, const uint8_t *bytes, size_t length);
uint32_t fr_verify_private(const uint16_t *path);

uint32_t fr_check_regular(const uint16_t *path);

uint32_t fr_verify_private_directory(const uint16_t *path);

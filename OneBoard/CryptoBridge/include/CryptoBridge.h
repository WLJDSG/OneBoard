#ifndef ONEBOARD_CRYPTO_BRIDGE_H
#define ONEBOARD_CRYPTO_BRIDGE_H
#include <stddef.h>
int ob_cipher(const char *name, const unsigned char *key, size_t key_len, const unsigned char *iv, size_t iv_len, const unsigned char *input, size_t input_len, int decrypt, int padding, unsigned char **output, size_t *output_len);
int ob_sm3(const unsigned char *input, size_t input_len, unsigned char **output, size_t *output_len);
int ob_keypair(int sm2, int bits, char **private_pem, char **public_pem);
int ob_asymmetric(int sm2, int decrypt, int pkcs1, const char *pem, const unsigned char *input, size_t input_len, unsigned char **output, size_t *output_len);
int ob_signature(const char *algorithm, int verify, const char *key, const char *sm2_id, const unsigned char *input, size_t input_len, const unsigned char *signature, size_t signature_len, unsigned char **output, size_t *output_len);
int ob_hmac_sm3(const unsigned char *key, size_t key_len, const unsigned char *input, size_t input_len, unsigned char **output, size_t *output_len);
void ob_free(void *data);
#endif

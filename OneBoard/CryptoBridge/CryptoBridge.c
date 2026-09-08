#include "CryptoBridge.h"
#include <openssl/evp.h>
#include <openssl/pem.h>
#include <openssl/rsa.h>
#include <openssl/err.h>
#include <openssl/decoder.h>
#include <openssl/ecdsa.h>
#include <string.h>
#include <limits.h>

static EVP_PKEY *read_key(const char *text, int private_key) {
    EVP_PKEY *key = NULL;
    const unsigned char *data = (const unsigned char *)text;
    size_t length = strlen(text);
    unsigned char *decoded = NULL;
    if (strncmp(text, "-----BEGIN", 10) != 0) {
        decoded = OPENSSL_malloc(length + 1);
        int n = decoded ? EVP_DecodeBlock(decoded, data, (int)length) : -1;
        if (n < 0) { OPENSSL_free(decoded); return NULL; }
        if (length && text[length-1] == '=') n--;
        if (length > 1 && text[length-2] == '=') n--;
        data = decoded; length = (size_t)n;
    }
    OSSL_DECODER_CTX *decoder = OSSL_DECODER_CTX_new_for_pkey(&key, NULL, NULL, NULL,
        private_key ? EVP_PKEY_KEYPAIR : EVP_PKEY_PUBLIC_KEY, NULL, NULL);
    if (decoder) OSSL_DECODER_CTX_set_passphrase(decoder, (const unsigned char *)"", 0);
    if (!decoder || OSSL_DECODER_from_data(decoder, &data, &length) != 1) { EVP_PKEY_free(key); key = NULL; }
    OSSL_DECODER_CTX_free(decoder); OPENSSL_free(decoded);
    return key;
}

// 通过 EVP 使用 OpenSSL 的实现；错误不携带输入或密钥。
void ob_free(void *data) { OPENSSL_free(data); }
int ob_cipher(const char *name, const unsigned char *key, size_t key_len, const unsigned char *iv, size_t iv_len, const unsigned char *input, size_t input_len, int decrypt, int padding, unsigned char **output, size_t *output_len) {
    int ok = 0, length = 0, tail = 0;
    EVP_CIPHER *cipher = EVP_CIPHER_fetch(NULL, name, NULL);
    EVP_CIPHER_CTX *ctx = EVP_CIPHER_CTX_new();
    *output = NULL; *output_len = 0;
    if (!cipher || !ctx || input_len > INT_MAX || key_len != (size_t)EVP_CIPHER_get_key_length(cipher) || iv_len != (size_t)EVP_CIPHER_get_iv_length(cipher)) goto done;
    *output = OPENSSL_malloc(input_len + EVP_MAX_BLOCK_LENGTH);
    if (!*output) goto done;
    if (EVP_CipherInit_ex2(ctx, cipher, key, iv, !decrypt, NULL) != 1) goto done;
    if (EVP_CIPHER_CTX_set_padding(ctx, padding) != 1) goto done;
    if (EVP_CipherUpdate(ctx, *output, &length, input, (int)input_len) != 1) goto done;
    if (EVP_CipherFinal_ex(ctx, *output + length, &tail) != 1) goto done;
    *output_len = (size_t)(length + tail); ok = 1;
done:
    if (!ok) { OPENSSL_free(*output); *output = NULL; }
    EVP_CIPHER_CTX_free(ctx); EVP_CIPHER_free(cipher); ERR_clear_error(); return ok;
}
int ob_sm3(const unsigned char *input, size_t input_len, unsigned char **output, size_t *output_len) {
    unsigned int length = 0;
    *output = OPENSSL_malloc(EVP_MAX_MD_SIZE); *output_len = 0;
    EVP_MD *md = EVP_MD_fetch(NULL, "SM3", NULL);
    int ok = *output && md && EVP_Digest(input, input_len, *output, &length, md, NULL) == 1;
    if (ok) *output_len = length; else { OPENSSL_free(*output); *output = NULL; }
    EVP_MD_free(md); ERR_clear_error(); return ok;
}
static char *copy_bio(BIO *bio) {
    char *data = NULL; long length = BIO_get_mem_data(bio, &data);
    if (length <= 0) return NULL;
    char *copy = OPENSSL_malloc((size_t)length + 1);
    if (copy) { memcpy(copy, data, (size_t)length); copy[length] = 0; }
    return copy;
}
int ob_keypair(int sm2, int bits, char **private_pem, char **public_pem) {
    int ok = 0;
    *private_pem = NULL; *public_pem = NULL;
    EVP_PKEY_CTX *ctx = EVP_PKEY_CTX_new_from_name(NULL, sm2 ? "SM2" : "RSA", NULL);
    EVP_PKEY *key = NULL;
    BIO *priv = BIO_new(BIO_s_mem()), *pub = BIO_new(BIO_s_mem());
    if (!ctx || !priv || !pub || EVP_PKEY_keygen_init(ctx) <= 0) goto done;
    if (!sm2 && EVP_PKEY_CTX_set_rsa_keygen_bits(ctx, bits) <= 0) goto done;
    if (EVP_PKEY_generate(ctx, &key) <= 0 || PEM_write_bio_PrivateKey(priv, key, NULL, NULL, 0, NULL, NULL) != 1 || PEM_write_bio_PUBKEY(pub, key) != 1) goto done;
    *private_pem = copy_bio(priv); *public_pem = copy_bio(pub);
    ok = *private_pem && *public_pem;
done:
    if (!ok) { OPENSSL_free(*private_pem); OPENSSL_free(*public_pem); *private_pem = NULL; *public_pem = NULL; }
    BIO_free(priv); BIO_free(pub); EVP_PKEY_free(key); EVP_PKEY_CTX_free(ctx); ERR_clear_error(); return ok;
}
int ob_asymmetric(int sm2, int decrypt, int pkcs1, const char *pem, const unsigned char *input, size_t input_len, unsigned char **output, size_t *output_len) {
    int ok = 0;
    *output = NULL; *output_len = 0;
    BIO *bio = BIO_new_mem_buf(pem, -1);
    EVP_PKEY *key = read_key(pem, decrypt);
    EVP_PKEY_CTX *ctx = key ? EVP_PKEY_CTX_new(key, NULL) : NULL;
    if (!ctx || !EVP_PKEY_is_a(key, sm2 ? "SM2" : "RSA")) goto done;
    if ((decrypt ? EVP_PKEY_decrypt_init(ctx) : EVP_PKEY_encrypt_init(ctx)) <= 0) goto done;
    if (!sm2 && pkcs1 && EVP_PKEY_CTX_set_rsa_padding(ctx, RSA_PKCS1_PADDING) <= 0) goto done;
    if (!sm2 && !pkcs1 && (EVP_PKEY_CTX_set_rsa_padding(ctx, RSA_PKCS1_OAEP_PADDING) <= 0 || EVP_PKEY_CTX_set_rsa_oaep_md(ctx, EVP_sha256()) <= 0 || EVP_PKEY_CTX_set_rsa_mgf1_md(ctx, EVP_sha256()) <= 0)) goto done;
    if ((decrypt ? EVP_PKEY_decrypt(ctx, NULL, output_len, input, input_len) : EVP_PKEY_encrypt(ctx, NULL, output_len, input, input_len)) <= 0) goto done;
    *output = OPENSSL_malloc(*output_len);
    if (!*output) goto done;
    if ((decrypt ? EVP_PKEY_decrypt(ctx, *output, output_len, input, input_len) : EVP_PKEY_encrypt(ctx, *output, output_len, input, input_len)) <= 0) goto done;
    ok = 1;
done:
    if (!ok) { OPENSSL_free(*output); *output = NULL; *output_len = 0; }
    EVP_PKEY_CTX_free(ctx); EVP_PKEY_free(key); BIO_free(bio); ERR_clear_error(); return ok;
}

// 验签返回 1 为有效、0 为不匹配、-1 为参数/密钥错误。
int ob_signature(const char *algorithm, int verify, const char *key_text, const char *sm2_id, const unsigned char *input, size_t input_len, const unsigned char *signature, size_t signature_len, unsigned char **output, size_t *output_len) {
    int status = -1;
    int sm2 = strcmp(algorithm, "SM2") == 0, ec = strcmp(algorithm, "ES256") == 0;
    int pss = strcmp(algorithm, "PS256") == 0;
    const EVP_MD *md = sm2 ? EVP_sm3() : (strcmp(algorithm, "RS384") == 0 ? EVP_sha384() : (strcmp(algorithm, "RS512") == 0 ? EVP_sha512() : EVP_sha256()));
    EVP_PKEY *key = read_key(key_text, !verify);
    EVP_MD_CTX *ctx = EVP_MD_CTX_new();
    EVP_PKEY_CTX *pctx = NULL;
    ECDSA_SIG *ecsig = NULL;
    unsigned char *der = NULL;
    *output = NULL; *output_len = 0;
    if (!key || !ctx || !EVP_PKEY_is_a(key, sm2 ? "SM2" : ec ? "EC" : "RSA")) goto done;
    if (ec) {
        char group[80]; size_t length = 0;
        if (EVP_PKEY_get_utf8_string_param(key, "group", group, sizeof(group), &length) != 1 || strcmp(group, "prime256v1") != 0) goto done;
    }
    if ((verify ? EVP_DigestVerifyInit(ctx, &pctx, md, NULL, key) : EVP_DigestSignInit(ctx, &pctx, md, NULL, key)) <= 0) goto done;
    if (sm2 && EVP_PKEY_CTX_set1_id(pctx, sm2_id, (int)strlen(sm2_id)) <= 0) goto done;
    if (!sm2 && !ec && EVP_PKEY_CTX_set_rsa_padding(pctx, pss ? RSA_PKCS1_PSS_PADDING : RSA_PKCS1_PADDING) <= 0) goto done;
    if (pss && (EVP_PKEY_CTX_set_rsa_mgf1_md(pctx, EVP_sha256()) <= 0 || EVP_PKEY_CTX_set_rsa_pss_saltlen(pctx, 32) <= 0)) goto done;
    if (verify) {
        if (ec) {
            if (signature_len != 64) { status = 0; goto done; }
            ecsig = ECDSA_SIG_new();
            BIGNUM *r = BN_bin2bn(signature, 32, NULL), *s = BN_bin2bn(signature + 32, 32, NULL);
            if (!ecsig || !r || !s || ECDSA_SIG_set0(ecsig, r, s) != 1) { BN_free(r); BN_free(s); goto done; }
            int length = i2d_ECDSA_SIG(ecsig, &der);
            if (length <= 0) goto done;
            signature = der; signature_len = (size_t)length;
        }
        status = EVP_DigestVerify(ctx, signature, signature_len, input, input_len) == 1 ? 1 : 0;
    } else {
        if (EVP_DigestSign(ctx, NULL, output_len, input, input_len) <= 0) goto done;
        *output = OPENSSL_malloc(*output_len);
        if (!*output || EVP_DigestSign(ctx, *output, output_len, input, input_len) <= 0) goto done;
        status = 1;
    }
done:
    if (status != 1) { OPENSSL_free(*output); *output = NULL; *output_len = 0; }
    OPENSSL_free(der); ECDSA_SIG_free(ecsig); EVP_MD_CTX_free(ctx); EVP_PKEY_free(key); ERR_clear_error(); return status;
}

int ob_hmac_sm3(const unsigned char *key, size_t key_len, const unsigned char *input, size_t input_len, unsigned char **output, size_t *output_len) {
    *output = OPENSSL_malloc(32); *output_len = 0;
    int ok = *output && EVP_Q_mac(NULL, "HMAC", NULL, "SM3", NULL, key, key_len, input, input_len, *output, 32, output_len) != NULL;
    if (!ok) { OPENSSL_free(*output); *output = NULL; }
    ERR_clear_error(); return ok;
}

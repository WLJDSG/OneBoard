# CryptoBridge · include

声明 Swift 通过 C ABI 调用的密码运算接口。

[CryptoBridge.h](CryptoBridge.h) 声明对称加解密 `ob_cipher`、哈希 `ob_sm3`、密钥对生成 `ob_keypair`、非对称运算 `ob_asymmetric`、签名/验签 `ob_signature`、HMAC-SM3 和统一释放函数 `ob_free`。所有输出由调用方用 `ob_free` 释放；C 实现与静态库构建在上级目录。

头文件保持纯 C 声明，不引入 Objective-C 或 Swift 类型，由 Swift 侧封装负责错误映射。

[返回 CryptoBridge](../README.md) · [工程结构](../../README.md)

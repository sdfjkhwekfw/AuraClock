//
//  clockformat.h
//  AuraClock - 锁屏时间格式化接口
//

#ifndef CLOCKFORMAT_H
#define CLOCKFORMAT_H

#import <Foundation/Foundation.h>

#ifdef __cplusplus
extern "C" {
#endif

// 当前完整时间字符串（合并模式）：跟随系统 12/24 小时制，带冒号，例如 12:04 / 9:05
NSString *ltTimeString(void);

#ifdef __cplusplus
}
#endif

#endif

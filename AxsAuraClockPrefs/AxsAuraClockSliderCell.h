#pragma once

#import <Preferences/PSTableCell.h>
#import <Preferences/PSSpecifier.h>
#include <math.h>

@protocol AxsAuraClockSliderCellHandler <NSObject>
- (double)axs_auraclock_sliderValueForSpecifier:(PSSpecifier *)specifier;
- (void)axs_auraclock_setSliderValue:(double)value specifier:(PSSpecifier *)specifier;
@end

@interface AxsAuraClockSliderCell : PSTableCell
@property (nonatomic, weak) id<AxsAuraClockSliderCellHandler> handler;
- (void)axs_auraclock_reloadState;
@end

#import <UIKit/UIKit.h>
#import <AudioToolbox/AudioToolbox.h>
#import "anime_voice.h"
#import "fishhook.h"

constexpr int MAX_SAFE_FRAMES = 4096;
static AnimeVoiceState* g_state = NULL;
static AnimeVoiceParams g_params;
static BOOL g_enabled = YES;

// Diagnostic stats
static uint32_t g_lastFrames = 0;
static float g_lastRMS = 0.0f;
static NSTimeInterval g_lastHookTime = 0;

static OSStatus (*orig_AudioUnitRender)(AudioUnit inUnit, AudioUnitRenderActionFlags *ioActionFlags, const AudioTimeStamp *inTimeStamp, UInt32 inOutputBusNumber, UInt32 inNumberFrames, AudioBufferList *ioData);

static OSStatus my_AudioUnitRender(AudioUnit inUnit, AudioUnitRenderActionFlags *ioActionFlags, const AudioTimeStamp *inTimeStamp, UInt32 inOutputBusNumber, UInt32 inNumberFrames, AudioBufferList *ioData) {
    OSStatus status = orig_AudioUnitRender(inUnit, ioActionFlags, inTimeStamp, inOutputBusNumber, inNumberFrames, ioData);
    
    // ĐỘT PHÁ: Chỉ xử lý luồng Micro (Bus 1) trên Discord, bỏ qua Loa ngoài (Bus 0)
    if (status == noErr && g_enabled && g_state && ioData && inOutputBusNumber == 1 && inNumberFrames <= MAX_SAFE_FRAMES) {
        for (UInt32 i = 0; i < ioData->mNumberBuffers; i++) {
            AudioBuffer *buffer = &ioData->mBuffers[i];
            
            // Discord thu âm bằng Float32. Nếu không phải float, bỏ qua để chống nhiễu
            if (buffer->mData && buffer->mDataByteSize == inNumberFrames * sizeof(float)) {
                float *samples = (float *)buffer->mData;
                float tempOut[MAX_SAFE_FRAMES];
                
                uint32_t produced = anime_voice_process(g_state, samples, inNumberFrames, tempOut, inNumberFrames, &g_params);
                
                memcpy(samples, tempOut, produced * sizeof(float));
                if (inNumberFrames > produced) {
                    memset(samples + produced, 0, (inNumberFrames - produced) * sizeof(float));
                }
                
                // Trích xuất RMS ra UI (Giới hạn 10 FPS chống lag)
                NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
                if (now - g_lastHookTime > 0.1) {
                    g_lastHookTime = now;
                    g_lastFrames = inNumberFrames;
                    g_lastRMS = anime_voice_get_rms(samples, inNumberFrames);
                }
            }
        }
    }
    return status;
}

@interface AnimeOverlayWindow : UIWindow
@end
@implementation AnimeOverlayWindow
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hitView = [super hitTest:point withEvent:event];
    if (hitView == self || hitView == self.rootViewController.view) return nil;
    return hitView;
}
@end

@interface AnimeViewController : UIViewController
@property (nonatomic, strong) UIVisualEffectView *panelView;
@property (nonatomic, strong) UIButton *floatingBtn;
@property (nonatomic, strong) NSMutableArray<UISlider*> *sliders;
@property (nonatomic, strong) UILabel *diagLabel;
@property (nonatomic, strong) UIProgressView *meterView;
@property (nonatomic, strong) NSTimer *uiTimer;
@end

@implementation AnimeViewController
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor clearColor];
    self.sliders = [NSMutableArray array];
    
    // Load Settings
    NSUserDefaults *def = [NSUserDefaults standardUserDefaults];
    g_params.pitch_shift = [def floatForKey:@"av_pitch"] ?: 1.0f;
    g_params.brightness = [def floatForKey:@"av_bright"] ?: 0.2f;
    g_params.pre_amp = [def floatForKey:@"av_pre"] ?: 1.5f;
    g_params.volume_boost = [def floatForKey:@"av_vol"] ?: 1.2f;
    g_params.reverb_level = [def floatForKey:@"av_rev"] ?: 0.1f;
    g_params.noise_gate = [def floatForKey:@"av_gate"] ?: 0.01f;
    g_params.chorus_depth = 0.0f;
    g_params.enable_soft_clip = true;

    // Nút nổi thông minh
    self.floatingBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    self.floatingBtn.frame = CGRectMake(20, 100, 50, 50);
    self.floatingBtn.backgroundColor = [[UIColor systemPurpleColor] colorWithAlphaComponent:0.9];
    self.floatingBtn.layer.cornerRadius = 25;
    [self.floatingBtn setTitle:@"🎙️" forState:UIControlStateNormal];
    self.floatingBtn.titleLabel.font = [UIFont systemFontOfSize:24];
    [self.floatingBtn addTarget:self action:@selector(togglePanel) forControlEvents:UIControlEventTouchUpInside];
    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(dragBtn:)];
    [self.floatingBtn addGestureRecognizer:pan];
    [self.view addSubview:self.floatingBtn];
    [self resetFadeTimer];
    
    // Menu Kính mờ
    UIBlurEffect *blurEffect = [UIBlurEffect effectWithStyle:UIBlurEffectStyleDark];
    self.panelView = [[UIVisualEffectView alloc] initWithEffect:blurEffect];
    self.panelView.frame = CGRectMake(20, 160, 290, 420);
    self.panelView.layer.cornerRadius = 15;
    self.panelView.clipsToBounds = YES;
    self.panelView.hidden = YES;
    [self.view addSubview:self.panelView];
    
    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(15, 10, 200, 30)];
    title.text = @"⚡ AnimeVoice V5.0";
    title.textColor = [UIColor systemPurpleColor];
    title.font = [UIFont boldSystemFontOfSize:17];
    [self.panelView.contentView addSubview:title];
    
    UISwitch *onOff = [[UISwitch alloc] initWithFrame:CGRectMake(225, 10, 50, 30)];
    onOff.onTintColor = [UIColor systemPurpleColor];
    onOff.on = g_enabled;
    [onOff addTarget:self action:@selector(toggleVoice:) forControlEvents:UIControlEventValueChanged];
    [self.panelView.contentView addSubview:onOff];
    
    // Live dB Meter
    self.meterView = [[UIProgressView alloc] initWithFrame:CGRectMake(15, 45, 260, 5)];
    self.meterView.progressTintColor = [UIColor systemGreenColor];
    self.meterView.trackTintColor = [UIColor darkGrayColor];
    [self.panelView.contentView addSubview:self.meterView];
    
    // Presets
    UISegmentedControl *presetCtrl = [[UISegmentedControl alloc] initWithItems:@[@"Gốc", @"Trầm", @"Baby", @"Quỷ"]];
    presetCtrl.frame = CGRectMake(15, 60, 260, 30);
    presetCtrl.selectedSegmentIndex = 0;
    presetCtrl.selectedSegmentTintColor = [UIColor systemPurpleColor];
    [presetCtrl addTarget:self action:@selector(presetChanged:) forControlEvents:UIControlEventValueChanged];
    [self.panelView.contentView addSubview:presetCtrl];
    
    // Sliders
    [self addSlider:@"🎚️ Pitch (Ép Giọng)" y:100 min:0.4 max:2.0 value:g_params.pitch_shift tag:0];
    [self addSlider:@"✨ Clarity (Độ Trong)" y:145 min:0.0 max:1.5 value:g_params.brightness tag:1];
    [self addSlider:@"🎤 Pre-Amp (Độ Nhạy)" y:190 min:1.0 max:5.0 value:g_params.pre_amp tag:2];
    [self addSlider:@"🔊 Master (Âm Lượng)" y:235 min:1.0 max:5.0 value:g_params.volume_boost tag:3];
    [self addSlider:@"🌊 Reverb (Vang 3D)" y:280 min:0.0 max:1.0 value:g_params.reverb_level tag:4];
    [self addSlider:@"🔇 Gate (Lọc Tiếng Ồn)" y:325 min:0.0 max:0.1 value:g_params.noise_gate tag:5];
    
    // Bảng Chẩn Đoán (Console)
    self.diagLabel = [[UILabel alloc] initWithFrame:CGRectMake(15, 375, 260, 35)];
    self.diagLabel.numberOfLines = 2;
    self.diagLabel.font = [UIFont fontWithName:@"Courier-Bold" size:10];
    self.diagLabel.textColor = [UIColor greenColor];
    self.diagLabel.backgroundColor = [UIColor colorWithWhite:0 alpha:0.5];
    self.diagLabel.layer.cornerRadius = 5;
    self.diagLabel.clipsToBounds = YES;
    [self.panelView.contentView addSubview:self.diagLabel];
    
    // Timer update Console & Meter
    self.uiTimer = [NSTimer scheduledTimerWithTimeInterval:0.1 repeats:YES block:^(NSTimer * _Nonnull timer) {
        float db = 20 * log10f(g_lastRMS + 1e-6);
        float progress = (db + 60.0f) / 60.0f; // Map -60dB -> 0dB to 0.0 -> 1.0
        [self.meterView setProgress:fmaxf(0.0f, fminf(1.0f, progress)) animated:YES];
        
        self.diagLabel.text = [NSString stringWithFormat:@" HOOK: ACTIVE | BUS: 1 (MIC)\n FRAMES: %d | VOL: %.1f dB", g_lastFrames, db];
    }];
}

- (void)addSlider:(NSString*)name y:(CGFloat)y min:(float)min max:(float)max value:(float)val tag:(NSInteger)tag {
    UILabel *lbl = [[UILabel alloc] initWithFrame:CGRectMake(15, y, 200, 15)];
    lbl.text = name; lbl.textColor = [UIColor whiteColor]; lbl.font = [UIFont boldSystemFontOfSize:12];
    [self.panelView.contentView addSubview:lbl];
    
    UISlider *slider = [[UISlider alloc] initWithFrame:CGRectMake(15, y+15, 260, 30)];
    slider.minimumValue = min; slider.maximumValue = max; slider.value = val;
    slider.tag = tag;
    slider.tintColor = [UIColor systemPurpleColor];
    [slider addTarget:self action:@selector(sliderChanged:) forControlEvents:UIControlEventValueChanged];
    [self.panelView.contentView addSubview:slider];
    [self.sliders addObject:slider];
}

- (void)presetChanged:(UISegmentedControl *)sender {
    switch (sender.selectedSegmentIndex) {
        case 0: g_params = (AnimeVoiceParams){1.0f, 0.2f, 0.1f, 1.5f, 1.2f, 0.01f, 0.0f, false}; break;
        case 1: g_params = (AnimeVoiceParams){0.65f, 0.3f, 0.3f, 2.0f, 1.5f, 0.02f, 0.1f, true}; break;
        case 2: g_params = (AnimeVoiceParams){1.6f, 0.8f, 0.2f, 1.8f, 1.1f, 0.03f, 0.0f, false}; break;
        case 3: g_params = (AnimeVoiceParams){0.5f, 0.5f, 0.6f, 3.5f, 1.8f, 0.04f, 0.5f, true}; break;
    }
    for (UISlider *s in self.sliders) {
        if (s.tag == 0) s.value = g_params.pitch_shift;
        if (s.tag == 1) s.value = g_params.brightness;
        if (s.tag == 2) s.value = g_params.pre_amp;
        if (s.tag == 3) s.value = g_params.volume_boost;
        if (s.tag == 4) s.value = g_params.reverb_level;
        if (s.tag == 5) s.value = g_params.noise_gate;
    }
    [self saveSettings];
}

- (void)sliderChanged:(UISlider *)sender {
    if (sender.tag == 0) g_params.pitch_shift = sender.value;
    if (sender.tag == 1) g_params.brightness = sender.value;
    if (sender.tag == 2) g_params.pre_amp = sender.value;
    if (sender.tag == 3) g_params.volume_boost = sender.value;
    if (sender.tag == 4) g_params.reverb_level = sender.value;
    if (sender.tag == 5) g_params.noise_gate = sender.value;
    [self saveSettings];
}

- (void)saveSettings {
    NSUserDefaults *def = [NSUserDefaults standardUserDefaults];
    [def setFloat:g_params.pitch_shift forKey:@"av_pitch"];
    [def setFloat:g_params.brightness forKey:@"av_bright"];
    [def setFloat:g_params.pre_amp forKey:@"av_pre"];
    [def setFloat:g_params.volume_boost forKey:@"av_vol"];
    [def setFloat:g_params.reverb_level forKey:@"av_rev"];
    [def setFloat:g_params.noise_gate forKey:@"av_gate"];
}

- (void)dragBtn:(UIPanGestureRecognizer *)pan {
    CGPoint p = [pan locationInView:self.view];
    self.floatingBtn.center = p;
    self.floatingBtn.alpha = 1.0;
    
    if (pan.state == UIGestureRecognizerStateEnded) {
        // Auto-Snap về lề
        CGFloat edgeX = (p.x < self.view.bounds.size.width / 2) ? 35 : self.view.bounds.size.width - 35;
        [UIView animateWithDuration:0.3 animations:^{ self.floatingBtn.center = CGPointMake(edgeX, p.y); }];
        [self resetFadeTimer];
    }
}

- (void)resetFadeTimer {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(fadeBubble) object:nil];
    self.floatingBtn.alpha = 1.0;
    [self performSelector:@selector(fadeBubble) withObject:nil afterDelay:3.0];
}
- (void)fadeBubble {
    if (self.panelView.hidden) {
        [UIView animateWithDuration:0.5 animations:^{ self.floatingBtn.alpha = 0.4; }];
    }
}

- (void)togglePanel {
    self.panelView.hidden = !self.panelView.hidden;
    [self resetFadeTimer];
}

- (void)toggleVoice:(UISwitch *)sender {
    g_enabled = sender.isOn;
}
@end

@interface AnimeVoiceLoader : NSObject
@end
@implementation AnimeVoiceLoader
+ (void)load {
    g_state = anime_voice_create(48000);
    rebind_symbols((struct rebinding[1]){ {"AudioUnitRender", (void*)my_AudioUnitRender, (void**)&orig_AudioUnitRender} }, 1);
    
    [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification * _Nonnull note) {
        (void)note;
        static AnimeOverlayWindow *overlay = nil;
        if (overlay) return; 
        
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            UIWindowScene *activeScene = nil;
            if (@available(iOS 13.0, *)) {
                for (UIWindowScene *s in [UIApplication sharedApplication].connectedScenes) {
                    if (s.activationState == UISceneActivationStateForegroundActive) { activeScene = s; break; }
                }
            }
            overlay = activeScene ? [[AnimeOverlayWindow alloc] initWithWindowScene:activeScene] : [[AnimeOverlayWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
            overlay.windowLevel = UIWindowLevelStatusBar + 100;
            overlay.backgroundColor = [UIColor clearColor]; 
            overlay.hidden = NO;
            overlay.rootViewController = [[AnimeViewController alloc] init];
        });
    }];
}
@end
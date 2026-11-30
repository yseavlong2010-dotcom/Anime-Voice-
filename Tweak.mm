#import <UIKit/UIKit.h>
#import <AudioToolbox/AudioToolbox.h>
#import "anime_voice.h"
#import "fishhook.h"

static AnimeVoiceState* g_state = NULL;
// Mặc định: Pitch 1.0, Trong 0.2, Vang 0.1, PreAmp 1.5, Tổng 1.2, Gate 0.01, Chorus 0.0
static AnimeVoiceParams g_params = {1.0f, 0.2f, 0.1f, 1.5f, 1.2f, 0.01f, 0.0f, true};
static BOOL g_enabled = YES;

static OSStatus (*orig_AudioUnitRender)(AudioUnit inUnit, AudioUnitRenderActionFlags *ioActionFlags, const AudioTimeStamp *inTimeStamp, UInt32 inOutputBusNumber, UInt32 inNumberFrames, AudioBufferList *ioData);

static OSStatus my_AudioUnitRender(AudioUnit inUnit, AudioUnitRenderActionFlags *ioActionFlags, const AudioTimeStamp *inTimeStamp, UInt32 inOutputBusNumber, UInt32 inNumberFrames, AudioBufferList *ioData) {
    OSStatus status = orig_AudioUnitRender(inUnit, ioActionFlags, inTimeStamp, inOutputBusNumber, inNumberFrames, ioData);
    
    if (status == noErr && g_enabled && g_state && ioData && inNumberFrames <= 4096) {
        for (UInt32 i = 0; i < ioData->mNumberBuffers; i++) {
            AudioBuffer *buffer = &ioData->mBuffers[i];
            if (buffer->mData && buffer->mDataByteSize > 0) {
                float *samples = (float *)buffer->mData;
                UInt32 frames = buffer->mDataByteSize / sizeof(float);
                
                if (frames > 4096) continue;
                
                float tempOut[4096];
                uint32_t produced = anime_voice_process(g_state, samples, frames, tempOut, frames, &g_params);
                
                memcpy(samples, tempOut, produced * sizeof(float));
                if (frames > produced) {
                    memset(samples + produced, 0, (frames - produced) * sizeof(float));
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
@end

@implementation AnimeViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor clearColor];
    self.sliders = [NSMutableArray array];
    
    // Nút nổi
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
    
    // Kính mờ
    UIBlurEffect *blurEffect = [UIBlurEffect effectWithStyle:UIBlurEffectStyleDark];
    self.panelView = [[UIVisualEffectView alloc] initWithEffect:blurEffect];
    self.panelView.frame = CGRectMake(20, 160, 280, 360); // Kéo dài UI ra thêm
    self.panelView.layer.cornerRadius = 15;
    self.panelView.clipsToBounds = YES;
    self.panelView.hidden = YES;
    self.panelView.layer.borderWidth = 1.0;
    self.panelView.layer.borderColor = [UIColor purpleColor].CGColor;
    [self.view addSubview:self.panelView];
    
    // Header
    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(15, 10, 200, 30)];
    title.text = @"Lõi Voice Mod V13";
    title.textColor = [UIColor systemPurpleColor];
    title.font = [UIFont boldSystemFontOfSize:16];
    [self.panelView.contentView addSubview:title];
    
    UISwitch *onOff = [[UISwitch alloc] initWithFrame:CGRectMake(215, 10, 50, 30)];
    onOff.onTintColor = [UIColor systemPurpleColor];
    onOff.on = g_enabled;
    [onOff addTarget:self action:@selector(toggleVoice:) forControlEvents:UIControlEventValueChanged];
    [self.panelView.contentView addSubview:onOff];
    
    // 5 Presets xào từ file JS
    UISegmentedControl *presetCtrl = [[UISegmentedControl alloc] initWithItems:@[@"Gốc", @"Trầm", @"Baby", @"Quỷ", @"Robot"]];
    presetCtrl.frame = CGRectMake(15, 45, 250, 30);
    presetCtrl.selectedSegmentIndex = 0;
    presetCtrl.selectedSegmentTintColor = [UIColor systemPurpleColor];
    [presetCtrl setTitleTextAttributes:@{NSForegroundColorAttributeName: [UIColor whiteColor]} forState:UIControlStateSelected];
    [presetCtrl addTarget:self action:@selector(presetChanged:) forControlEvents:UIControlEventValueChanged];
    [self.panelView.contentView addSubview:presetCtrl];
    
    // Các thanh trượt mô phỏng tính năng của Tool Xả
    [self addSlider:@"Pitch (Cao/Thấp)" y:85 min:0.4 max:2.0 value:g_params.pitch_shift tag:0];
    [self addSlider:@"Clarity (Độ Trong Rõ)" y:130 min:0.0 max:1.5 value:g_params.brightness tag:1];
    [self addSlider:@"Pre-Amp (Độ Nhạy Mic)" y:175 min:1.0 max:5.0 value:g_params.pre_amp tag:2];
    [self addSlider:@"Master (Độ To Cuối)" y:220 min:1.0 max:5.0 value:g_params.volume_boost tag:3];
    [self addSlider:@"Reverb (Vang 3D)" y:265 min:0.0 max:1.0 value:g_params.reverb_level tag:4];
    [self addSlider:@"Gate (Cắt Ồn dB)" y:310 min:0.0 max:0.1 value:g_params.noise_gate tag:5];
}

- (void)addSlider:(NSString*)name y:(CGFloat)y min:(float)min max:(float)max value:(float)val tag:(NSInteger)tag {
    UILabel *lbl = [[UILabel alloc] initWithFrame:CGRectMake(15, y, 200, 15)];
    lbl.text = name; lbl.textColor = [UIColor whiteColor]; lbl.font = [UIFont boldSystemFontOfSize:11];
    [self.panelView.contentView addSubview:lbl];
    
    UISlider *slider = [[UISlider alloc] initWithFrame:CGRectMake(15, y+15, 250, 30)];
    slider.minimumValue = min; slider.maximumValue = max; slider.value = val;
    slider.tag = tag;
    slider.tintColor = [UIColor systemPurpleColor];
    [slider addTarget:self action:@selector(sliderChanged:) forControlEvents:UIControlEventValueChanged];
    [self.panelView.contentView addSubview:slider];
    [self.sliders addObject:slider];
}

- (void)presetChanged:(UISegmentedControl *)sender {
    switch (sender.selectedSegmentIndex) {
        case 0: // Gốc
            g_params = (AnimeVoiceParams){1.0f, 0.2f, 0.1f, 1.5f, 1.2f, 0.01f, 0.0f, false}; break;
        case 1: // Trầm Quyền Lực
            g_params = (AnimeVoiceParams){0.65f, 0.3f, 0.3f, 2.0f, 1.5f, 0.02f, 0.1f, true}; break;
        case 2: // Baby Siêu Nét
            g_params = (AnimeVoiceParams){1.6f, 0.8f, 0.2f, 1.8f, 1.1f, 0.03f, 0.0f, false}; break;
        case 3: // Ác Quỷ (Vang địa ngục, Distortion/Saturation)
            g_params = (AnimeVoiceParams){0.5f, 0.5f, 0.6f, 3.5f, 1.8f, 0.04f, 0.5f, true}; break;
        case 4: // Cyborg / Robot (Dao động LFO cực mạnh)
            g_params = (AnimeVoiceParams){1.0f, 0.6f, 0.1f, 1.5f, 1.3f, 0.01f, 1.0f, true}; break;
    }
    
    // Đồng bộ lại 6 Slider UI
    for (UISlider *s in self.sliders) {
        if (s.tag == 0) s.value = g_params.pitch_shift;
        if (s.tag == 1) s.value = g_params.brightness;
        if (s.tag == 2) s.value = g_params.pre_amp;
        if (s.tag == 3) s.value = g_params.volume_boost;
        if (s.tag == 4) s.value = g_params.reverb_level;
        if (s.tag == 5) s.value = g_params.noise_gate;
    }
}

- (void)sliderChanged:(UISlider *)sender {
    if (sender.tag == 0) g_params.pitch_shift = sender.value;
    if (sender.tag == 1) g_params.brightness = sender.value;
    if (sender.tag == 2) g_params.pre_amp = sender.value;
    if (sender.tag == 3) g_params.volume_boost = sender.value;
    if (sender.tag == 4) g_params.reverb_level = sender.value;
    if (sender.tag == 5) g_params.noise_gate = sender.value;
}

- (void)dragBtn:(UIPanGestureRecognizer *)pan {
    CGPoint p = [pan locationInView:self.view];
    self.floatingBtn.center = p;
}

- (void)togglePanel {
    self.panelView.hidden = !self.panelView.hidden;
}

- (void)toggleVoice:(UISwitch *)sender {
    g_enabled = sender.isOn;
}

@end

@interface AnimeVoiceLoader : NSObject
@end

@implementation AnimeVoiceLoader
+ (void)load {
    g_state = anime_voice_create(44100);
    rebind_symbols((struct rebinding[1]){
        {"AudioUnitRender", (void*)my_AudioUnitRender, (void**)&orig_AudioUnitRender}
    }, 1);
    
    [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidBecomeActiveNotification 
                                                      object:nil 
                                                       queue:[NSOperationQueue mainQueue] 
                                                  usingBlock:^(NSNotification * _Nonnull note) {
        (void)note; 
        static AnimeOverlayWindow *overlay = nil;
        if (overlay) return; 
        
        UIWindowScene *activeScene = nil;
        if (@available(iOS 13.0, *)) {
            for (UIWindowScene *scene in [UIApplication sharedApplication].connectedScenes) {
                if (scene.activationState == UISceneActivationStateForegroundActive) {
                    activeScene = scene;
                    break;
                }
            }
        }
        
        if (activeScene) {
            overlay = [[AnimeOverlayWindow alloc] initWithWindowScene:activeScene];
        } else {
            overlay = [[AnimeOverlayWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
        }
        
        overlay.windowLevel = UIWindowLevelStatusBar + 100;
        overlay.backgroundColor = [UIColor clearColor]; 
        overlay.hidden = NO;
        overlay.rootViewController = [[AnimeViewController alloc] init];
    }];
}
@end
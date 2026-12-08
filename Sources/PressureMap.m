#import "PressureMap.h"
#import "Localization.h"
#import <IOKit/IOKitLib.h>
#include <stdlib.h>
#include <math.h>
#include <string.h>

typedef enum {
    PressureViewCloud, PressureViewTop, PressureViewFront, PressureViewSide
} PressureView;

typedef struct {
    int palette;
    int density;
    int angle;
    PressureView primaryView;
    BOOL below;
    BOOL cameraAcrossY;
    BOOL ripples;
    BOOL axes;
    BOOL temporalSmoothing;
    NSTimeInterval previewDelay;
    int radiusPercent;
    uint32_t background;
} PressureDisplaySettings;

typedef struct {
    CGFloat x;
    CGFloat y;
    NSTimeInterval began;
    CGFloat amplitude;
} PressureRenderedRipple;

enum { MaxColumns = 120, MaxRows = 83, PressureLimit = 3200, MaxRipples = 6 };
static const CGFloat CameraDistance = 20;
static const CGFloat PlotDepth = 2;
static const float ShapeExponent = 2.6f;
static const float DefaultPressureRadiusCM = 1.2f;
enum { MinRadiusPercent = 50, DefaultRadiusPercent = 100, MaxRadiusPercent = 200, RadiusStep = 5 };
enum { AxisTickLimit = 8 };

static float sampledPressure(float rawPressure) {
    return log1pf(fminf(rawPressure, PressureLimit));
}

static CGFloat axisFraction(CGFloat sample) {
    return sample / sampledPressure(PressureLimit);
}

static NSSize sensorSizeCentimeters(void) {
    const NSSize fallback = NSMakeSize(14.267, 8.509);
    io_iterator_t devices;
    if (IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleMultitouchDevice"), &devices)
        != KERN_SUCCESS) return fallback;

    NSSize size = fallback;
    int candidates = 0;
    io_service_t device;
    while ((device = IOIteratorNext(devices))) {
        CFMutableDictionaryRef properties = NULL;
        if (IORegistryEntryCreateCFProperties(device, &properties, kCFAllocatorDefault, 0) == KERN_SUCCESS) {
            NSDictionary *readings = CFBridgingRelease(properties);
            id width = readings[@"Sensor Surface Width"];
            id height = readings[@"Sensor Surface Height"];
            if ([width isKindOfClass:NSNumber.class] && [height isKindOfClass:NSNumber.class]) {
                // The registry reports sensor dimensions in hundredths of a millimeter.
                NSSize measured = NSMakeSize([width doubleValue] / 1000, [height doubleValue] / 1000);
                if (measured.width > 0 && measured.height > 0 && measured.height < CameraDistance) {
                    size = measured;
                    candidates++;
                }
            }
        }
        IOObjectRelease(device);
    }
    IOObjectRelease(devices);
    return candidates == 1 ? size : fallback;
}

typedef struct {
    int rows, columns;
    float values[MaxRows][MaxColumns];
    float front[MaxColumns];
    float side[MaxRows];
    TrackpadContact contacts[TrackpadMaxContacts];
    float minimum;
    float peak;
    float focusX;
    float focusY;
    float focusPressure;
    float colorStrength;
    const float (*temporalColors)[MaxColumns];
    int peakX;
    int peakY;
    int count;
} PressureField;

static CGFloat colorFraction(const PressureField *field, CGFloat sample) {
    CGFloat range = field->peak - field->minimum;
    return range > 0 ? fmin(1, fmax(0, (sample - field->minimum) / range)) : 0;
}

static CGFloat pointColorFraction(const PressureField *field, int x, int y) {
    return field->temporalColors ? field->temporalColors[y][x] : colorFraction(field, field->values[y][x]);
}

static int buildField(PressureField *field, TrackpadFrame frame, NSSize size, PressureDisplaySettings settings) {
    const int columns[] = {45, 90, 120};
    const int rows[] = {31, 62, 83};
    *field = (PressureField){.rows = rows[settings.density], .columns = columns[settings.density]};
    const float radius = DefaultPressureRadiusCM * settings.radiusPercent / 100.0f;
    const float scaleX = size.width / radius, scaleY = size.height / radius;
    const float limit = sampledPressure(PressureLimit);
    int strongest = 0;
    for (int i = 0; i < frame.fingers && i < TrackpadMaxContacts; i++) {
        TrackpadContact touch = frame.contacts[i];
        if (!isfinite(touch.x) || !isfinite(touch.y) || !isfinite(touch.force)) continue;
        touch.x = fminf(1, fmaxf(0, touch.x));
        touch.y = fminf(1, fmaxf(0, touch.y));
        touch.force = fmaxf(0, touch.force);
        if (touch.force > field->contacts[strongest].force) strongest = field->count;
        field->contacts[field->count++] = touch;

        // Rotate the one-dimensional kernel about its center in physical distance.
        const float sample = sampledPressure(touch.force);
        float horizontalSquared[MaxColumns];
        for (int x = 0; x < field->columns; x++) {
            float dx = (x / (float)(field->columns - 1) - touch.x) * scaleX;
            horizontalSquared[x] = dx * dx;
        }
        for (int y = 0; y < field->rows; y++) {
            float dy = (y / (float)(field->rows - 1) - touch.y) * scaleY;
            float ySquared = dy * dy;
            for (int x = 0; x < field->columns; x++) {
                // Soft addition fills a fraction of the remaining headroom at each point.
                float distanceSquared = horizontalSquared[x] + ySquared;
                float contribution = sample * expf(-0.5f * powf(distanceSquared, ShapeExponent / 2));
                float accumulated = field->values[y][x];
                field->values[y][x] = accumulated + contribution * (1 - accumulated / limit);
            }
        }
    }
    field->minimum = limit;
    TrackpadContact strongestTouch = field->contacts[strongest];
    float peakDistance = INFINITY;
    for (int y = 0; y < field->rows; y++) {
        float dy = (y / (float)(field->rows - 1) - strongestTouch.y) * size.height;
        for (int x = 0; x < field->columns; x++) {
            float value = field->values[y][x];
            float dx = (x / (float)(field->columns - 1) - strongestTouch.x) * size.width;
            float distance = dx * dx + dy * dy;
            if (value > field->peak || (value == field->peak && distance < peakDistance)) {
                field->peak = value;
                field->peakX = x;
                field->peakY = y;
                peakDistance = distance;
            }
            field->minimum = fminf(field->minimum, value);
            field->front[x] = fmaxf(field->front[x], value);
            field->side[y] = fmaxf(field->side[y], value);
        }
    }
    field->focusX = field->peak > 0 ? field->peakX / (float)(field->columns - 1) : 0.5f;
    field->focusY = field->peak > 0 ? field->peakY / (float)(field->rows - 1) : 0.5f;
    field->focusPressure = field->peak;
    field->colorStrength = field->peak > field->minimum ? 1 : 0;
    return strongest;
}

typedef struct { CGFloat r, g, b; } RGB;
static RGB mixColor(RGB a, RGB b, CGFloat t) {
    return (RGB){a.r + (b.r - a.r) * t, a.g + (b.g - a.g) * t, a.b + (b.b - a.b) * t};
}

static RGB pressureColor(int palette, CGFloat pressure, CGFloat foreground) {
    const RGB peakColors[] = {{226, 149, 249}, {97, 245, 191}, {255, 187, 105}, {241, 132, 163}};
    const RGB farBlue = {50 / 255.0, 71 / 255.0, 167 / 255.0};
    const RGB focusBlue = {97 / 255.0, 124 / 255.0, 214 / 255.0};
    const RGB nearBlue = {60 / 255.0, 189 / 255.0, 224 / 255.0};
    RGB blue = foreground < 0 ? mixColor(focusBlue, farBlue, -foreground) : mixColor(focusBlue, nearBlue, foreground);
    RGB peak = peakColors[palette];
    blue.r = fmin(1, fmax(0, blue.r + (peak.r / 255.0 - focusBlue.r) * pressure));
    blue.g = fmin(1, fmax(0, blue.g + (peak.g / 255.0 - focusBlue.g) * pressure));
    blue.b = fmin(1, fmax(0, blue.b + (peak.b / 255.0 - focusBlue.b) * pressure));
    return blue;
}

static void fill(CGContextRef ctx, RGB color, CGFloat light) {
    CGContextSetRGBFillColor(ctx, MIN(1, color.r * light), MIN(1, color.g * light), MIN(1, color.b * light), 1);
}

static void line(CGContextRef ctx, CGPoint a, CGPoint b) {
    CGContextMoveToPoint(ctx, a.x, a.y);
    CGContextAddLineToPoint(ctx, b.x, b.y);
    CGContextStrokePath(ctx);
}

static void label(NSString *text, NSPoint point, NSFont *font, NSColor *color) {
    [NSGraphicsContext saveGraphicsState];
    [text drawAtPoint:point withAttributes:@{NSFontAttributeName: font, NSForegroundColorAttributeName: color}];
    [NSGraphicsContext restoreGraphicsState];
}

static NSColor *mutedText(void) {
    return [NSColor colorWithSRGBRed:0.59 green:0.69 blue:0.81 alpha:1];
}

static void card(NSRect rect, NSString *title, RGB background) {
    NSBezierPath *path = [NSBezierPath bezierPathWithRoundedRect:rect xRadius:15 yRadius:15];
    [[NSColor colorWithSRGBRed:background.r * 0.25 green:background.g * 0.25 blue:background.b * 0.25 alpha:1] setFill];
    [path fill];
    [[NSColor colorWithSRGBRed:0.13 green:0.20 blue:0.31 alpha:1] setStroke];
    [path stroke];
    label(title, NSMakePoint(NSMinX(rect) + 18, NSMaxY(rect) - 32),
          [NSFont systemFontOfSize:13 weight:NSFontWeightSemibold], mutedText());
}

typedef struct {
    CGFloat sinElevation;
    CGFloat cosElevation;
    CGFloat focalLength;
    CGPoint center;
    BOOL acrossY;
} Camera;

typedef struct {
    CGPoint position;
    CGFloat viewDepth;
} ProjectedPoint;

static ProjectedPoint projectCameraAxes(Camera camera, CGFloat across, CGFloat receding, CGFloat z) {
    CGFloat depth = CameraDistance + receding * camera.cosElevation - z * camera.sinElevation;
    CGFloat up = receding * camera.sinElevation + z * camera.cosElevation;
    CGFloat magnification = camera.focalLength / depth;
    return (ProjectedPoint){
        .position = CGPointMake(camera.center.x + across * magnification, camera.center.y + up * magnification),
        .viewDepth = depth
    };
}

static ProjectedPoint project(Camera camera, CGFloat x, CGFloat y, CGFloat z) {
    return camera.acrossY ? projectCameraAxes(camera, -y, x, z) : projectCameraAxes(camera, x, y, z);
}

static Camera fittedCamera(NSRect rect, NSSize size, PressureDisplaySettings settings) {
    CGFloat radians = settings.angle * M_PI / 180;
    Camera camera = {.sinElevation = sin(radians) * (settings.below ? -1 : 1), .cosElevation = cos(radians),
                     .focalLength = 1, .acrossY = settings.cameraAcrossY};
    CGFloat minX = 0, maxX = 0, minY = 0, maxY = 0;
    CGFloat halfWidth = (camera.acrossY ? size.height : size.width) / 2;
    CGFloat halfDepth = (camera.acrossY ? size.width : size.height) / 2;
    for (int ix = -1; ix <= 1; ix += 2) {
        for (int iy = -1; iy <= 1; iy += 2) {
            for (int depth = 0; depth <= 1; depth++) {
                CGPoint point = projectCameraAxes(camera, ix * (halfWidth + 0.7), iy * halfDepth, -depth * PlotDepth).position;
                minX = fmin(minX, point.x);
                maxX = fmax(maxX, point.x);
                minY = fmin(minY, point.y);
                maxY = fmax(maxY, point.y);
            }
        }
    }
    camera.focalLength = fmin(NSWidth(rect) / (maxX - minX), NSHeight(rect) / (maxY - minY));
    camera.center = CGPointMake(NSMidX(rect) - camera.focalLength * (minX + maxX) / 2,
                                NSMidY(rect) - camera.focalLength * (minY + maxY) / 2);
    return camera;
}

static const NSTimeInterval RippleLifetime = 1.84;
static const CGFloat RippleSpeed = 10;

typedef struct {
    CGPoint origin;
    CGFloat radius;
    CGFloat width;
    CGFloat amplitude;
} RippleWave;

static CGFloat smoothFalloff(CGFloat progress) {
    CGFloat t = fmin(1, fmax(0, progress));
    return t * t * t * (10 + t * (6 * t - 15));
}

static RippleWave travelingWave(PressureRenderedRipple ripple, NSTimeInterval age) {
    CGFloat radius = age * RippleSpeed;
    CGFloat attack = smoothFalloff(age / 0.12);
    CGFloat fade = 1 - smoothFalloff((age - 0.36) / (RippleLifetime - 0.36));
    CGFloat width = 1.65 + 0.36 * age;
    // The outward and mirrored lobes overlap at launch, then separate as the ring expands.
    CGFloat gain = 0.5 + 0.5 * smoothFalloff(radius / width);
    return (RippleWave){CGPointMake(ripple.x, ripple.y), radius, width, ripple.amplitude * attack * fade * gain};
}

static CGFloat roundedPulse(CGFloat offset) {
    CGFloat envelope = fmax(0, 1 - offset * offset);
    return envelope * envelope * envelope;
}

static CGFloat waveProfile(CGFloat offset) {
    return roundedPulse(offset) - 0.28 * roundedPulse((offset + 0.82) / 1.24);
}

static CGFloat rippleDisplacement(RippleWave wave, CGFloat x, CGFloat y) {
    CGFloat dx = x - wave.origin.x, dy = y - wave.origin.y;
    CGFloat distance = sqrt(dx * dx + dy * dy);
    // Symmetry gives a level tangent at the origin. Both lobes meet the plane with zero slope and curvature.
    CGFloat outward = waveProfile((distance - wave.radius) / wave.width);
    CGFloat mirrored = waveProfile((-distance - wave.radius) / wave.width);
    return wave.amplitude * (outward + mirrored);
}

typedef struct {
    ProjectedPoint projected;
    float colorPosition;
} CloudPoint;

static int compareCloudDepth(const void *first, const void *second) {
    CGFloat a = ((const CloudPoint *)first)->projected.viewDepth;
    CGFloat b = ((const CloudPoint *)second)->projected.viewDepth;
    return a > b ? -1 : a < b;
}

typedef struct {
    uint8_t red, green, blue, alpha;
} Pixel;

static void drawBitmap(CGContextRef ctx, NSRect rect, Pixel *pixels, size_t width, size_t height) {
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef bitmap = CGBitmapContextCreate(pixels, width, height, 8, width * sizeof(Pixel), space,
                                                kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(space);
    if (!bitmap) return;
    CGImageRef image = CGBitmapContextCreateImage(bitmap);
    if (image) {
        CGContextDrawImage(ctx, rect, image);
        CGImageRelease(image);
    }
    CGContextRelease(bitmap);
}

static CGFloat circleOfConfusion(CGFloat viewDepth, CGFloat focusDepth) {
    // A thin lens spreads points in proportion to their difference in inverse depth.
    return fmin(3.6, fmax(0, fabs(1 / viewDepth - 1 / focusDepth) * 290 - 0.12));
}

static void drawPointSprites(CGContextRef ctx, NSRect rect, Camera camera, const CloudPoint *points, size_t count,
                             CGFloat focusDepth, CGFloat depthRange, int palette) {
    CGFloat scale = fmin(2, fmax(1, fabs(CGContextConvertSizeToDeviceSpace(ctx, CGSizeMake(1, 1)).width)));
    int width = (int)ceil(NSWidth(rect) * scale), height = (int)ceil(NSHeight(rect) * scale);
    Pixel *pixels = calloc((size_t)width * height, sizeof(*pixels));
    if (!pixels) return;

    for (size_t i = 0; i < count; i++) {
        CloudPoint point = points[i];
        CGFloat pressure = point.colorPosition;
        CGFloat foreground = fmin(1, fmax(-1, (focusDepth - point.projected.viewDepth) / depthRange));
        RGB color = pressureColor(palette, pressure, foreground);
        CGFloat x = (point.projected.position.x - NSMinX(rect)) * scale;
        CGFloat y = (NSMaxY(rect) - point.projected.position.y) * scale;
        CGFloat sharpRadius = scale * fmax(0.48, camera.focalLength / point.projected.viewDepth * (0.020 + pressure * 0.011));
        CGFloat blur = scale * circleOfConfusion(point.projected.viewDepth, focusDepth);
        CGFloat sharpRadiusSquared = sharpRadius * sharpRadius;
        CGFloat apertureSquared = sharpRadiusSquared + blur * blur;
        CGFloat bokehMix = fmin(1, blur / sharpRadius);
        CGFloat glow = fmax(sharpRadius * 2.25, sqrt(apertureSquared * 1.18));
        CGFloat sharpInverse = 1 / sharpRadiusSquared;
        CGFloat apertureInverse = 1 / apertureSquared;
        CGFloat sharpHaloStrength = (1 - bokehMix) * (0.16 + pressure * 0.19);
        CGFloat sharpCoreStrength = (1 - bokehMix) * (0.51 + pressure * 0.13);
        // Spread the light over the aperture disc as it grows instead of blurring the whole image.
        CGFloat apertureStrength = bokehMix * (0.46 + pressure * 0.33) * sharpRadiusSquared * apertureInverse;
        int firstY = MAX(0, (int)floor(y - glow)), lastY = MIN(height - 1, (int)floor(y + glow));
        int firstX = MAX(0, (int)floor(x - glow)), lastX = MIN(width - 1, (int)floor(x + glow));
        for (int row = firstY; row <= lastY; row++) {
            CGFloat dy = row + 0.5 - y;
            for (int col = firstX; col <= lastX; col++) {
                CGFloat dx = col + 0.5 - x;
                CGFloat distanceSquared = dx * dx + dy * dy;
                CGFloat sharpDistance = distanceSquared * sharpInverse;
                CGFloat diskDistance = distanceSquared * apertureInverse;
                if (sharpDistance >= 2.25 * 2.25 && diskDistance >= 1.18) continue;
                CGFloat halo = fmax(0, 1 - sharpDistance / (2.25 * 2.25));
                CGFloat core = fmax(0, 1 - sharpDistance);
                CGFloat diskEdge = fmin(1, fmax(0, (1.18 - diskDistance) / 0.36));
                CGFloat disk = diskEdge * (0.84 + 0.16 * fmin(1, diskDistance));
                CGFloat alpha = sharpHaloStrength * halo * halo + sharpCoreStrength * core + apertureStrength * disk;
                Pixel *pixel = &pixels[(size_t)row * width + col];
                CGFloat remaining = 1 - alpha;
                CGFloat coverage = 255 * alpha;
                pixel->red = (uint8_t)(color.r * coverage + pixel->red * remaining + 0.5);
                pixel->green = (uint8_t)(color.g * coverage + pixel->green * remaining + 0.5);
                pixel->blue = (uint8_t)(color.b * coverage + pixel->blue * remaining + 0.5);
                pixel->alpha = (uint8_t)(coverage + pixel->alpha * remaining + 0.5);
            }
        }
    }

    drawBitmap(ctx, rect, pixels, width, height);
    free(pixels);
}

static void drawPointCloud(CGContextRef ctx, NSRect rect, NSRect viewport, const PressureField *field, NSSize size,
                           PressureDisplaySettings settings, const RippleWave *waves, int waveCount) {
    Camera camera = fittedCamera(rect, size, settings);
    CGFloat halfWidth = (camera.acrossY ? size.height : size.width) / 2;
    CGFloat halfDepth = (camera.acrossY ? size.width : size.height) / 2;
    if (settings.axes) {
        CGPoint frontLeft = projectCameraAxes(camera, -halfWidth, -halfDepth, 0).position;
        CGPoint frontRight = projectCameraAxes(camera, halfWidth, -halfDepth, 0).position;
        CGPoint backRight = projectCameraAxes(camera, halfWidth, halfDepth, 0).position;
        CGPoint backLeft = projectCameraAxes(camera, -halfWidth, halfDepth, 0).position;
        CGContextSetLineWidth(ctx, 0.8);
        CGContextSetRGBStrokeColor(ctx, 0.28, 0.53, 0.72, 0.40);
        CGPoint padOutline[] = {frontLeft, frontRight, backRight, backLeft};
        CGContextAddLines(ctx, padOutline, 4);
        CGContextClosePath(ctx);
        CGContextStrokePath(ctx);

        NSFont *font = [NSFont monospacedDigitSystemFontOfSize:10 weight:NSFontWeightMedium];
        label(camera.acrossY ? @"Y" : @"X", NSMakePoint(frontRight.x + 8, frontRight.y - 6), font, mutedText());
        label(camera.acrossY ? @"X" : @"Y", NSMakePoint(backRight.x + 8, backRight.y - 6), font, mutedText());

        CGFloat axisX = -halfWidth - 0.6, axisY = -halfDepth;
        CGPoint start = projectCameraAxes(camera, axisX, axisY, 0).position;
        CGPoint end = projectCameraAxes(camera, axisX, axisY, -PlotDepth).position;
        line(ctx, start, end);
        int tickStep = start.y - end.y >= 82 ? 2 : 4;
        for (int tick = 0; tick <= AxisTickLimit; tick += tickStep) {
            CGPoint mark = projectCameraAxes(camera, axisX, axisY, -PlotDepth * axisFraction(tick)).position;
            line(ctx, CGPointMake(mark.x - 4, mark.y), mark);
            NSString *value = [NSString stringWithFormat:@"%d", tick];
            CGFloat width = [value sizeWithAttributes:@{NSFontAttributeName: font}].width;
            label(value, NSMakePoint(mark.x - width - 8, mark.y - 6), font, mutedText());
        }
    }

    CloudPoint *points = malloc((size_t)field->rows * field->columns * sizeof(*points));
    if (!points) return;
    size_t count = 0;
    for (int y = 0; y < field->rows; y++) {
        CGFloat padY = size.height * (y / (CGFloat)(field->rows - 1) - 0.5);
        for (int x = 0; x < field->columns; x++) {
            CGFloat padX = size.width * (x / (CGFloat)(field->columns - 1) - 0.5);
            float sample = field->values[y][x];
            CGFloat displacement = 0;
            for (int i = 0; i < waveCount; i++) {
                displacement += rippleDisplacement(waves[i], padX, padY);
            }
            CGFloat z = -PlotDepth * axisFraction(sample) + displacement;
            points[count++] = (CloudPoint){project(camera, padX, padY, z), pointColorFraction(field, x, y)};
        }
    }
    CGFloat focusX = size.width * (field->focusX - 0.5);
    CGFloat focusY = size.height * (field->focusY - 0.5);
    CGFloat focusDepth = project(camera, focusX, focusY, -PlotDepth * axisFraction(field->focusPressure)).viewDepth;
    qsort(points, count, sizeof(*points), compareCloudDepth);
    drawPointSprites(ctx, viewport, camera, points, count, focusDepth, fmax(0.1, halfDepth * camera.cosElevation), settings.palette);
    free(points);
}

static void drawTop(CGContextRef ctx, NSRect rect, const PressureField *field, NSSize size, int palette, BOOL axes) {
    CGFloat aspect = size.height / size.width;
    CGFloat width = MIN(NSWidth(rect), NSHeight(rect) / aspect);
    NSRect pad = NSMakeRect(NSMidX(rect) - width / 2, NSMidY(rect) - width * aspect / 2, width, width * aspect);
    Pixel pixels[MaxRows * MaxColumns];
    for (int row = 0; row < field->rows; row++) {
        for (int x = 0; x < field->columns; x++) {
            CGFloat pressure = pointColorFraction(field, x, field->rows - 1 - row);
            RGB color = mixColor((RGB){0.043, 0.085, 0.16}, pressureColor(palette, pressure, 0), sqrt(pressure));
            pixels[row * field->columns + x] = (Pixel){color.r * 255, color.g * 255, color.b * 255, 255};
        }
    }
    CGContextSaveGState(ctx);
    CGContextClipToRect(ctx, pad);
    CGContextSetInterpolationQuality(ctx, kCGInterpolationLow);
    // Align the texel centers with the physical sample positions, including the two outermost points.
    CGFloat halfStepX = NSWidth(pad) / (2 * (field->columns - 1));
    CGFloat halfStepY = NSHeight(pad) / (2 * (field->rows - 1));
    drawBitmap(ctx, NSInsetRect(pad, -halfStepX, -halfStepY), pixels, field->columns, field->rows);
    CGContextRestoreGState(ctx);
    if (axes) {
        CGContextSetRGBStrokeColor(ctx, 0.33, 0.56, 0.75, 0.7);
        CGContextSetLineWidth(ctx, 1);
        CGContextStrokeRect(ctx, pad);
    }
    for (int i = 0; i < field->count; i++) {
        TrackpadContact touch = field->contacts[i];
        CGFloat x = NSMinX(pad) + touch.x * NSWidth(pad);
        CGFloat y = NSMinY(pad) + touch.y * NSHeight(pad);
        NSRect dot = NSMakeRect(x - 3, y - 3, 6, 6);
        CGContextSetRGBStrokeColor(ctx, 0.02, 0.09, 0.15, 0.9);
        CGContextSetLineWidth(ctx, 3);
        CGContextStrokeEllipseInRect(ctx, dot);
        CGContextSetRGBStrokeColor(ctx, 0.78, 1, 1, 1);
        CGContextSetLineWidth(ctx, 1);
        CGContextStrokeEllipseInRect(ctx, dot);
    }
}

static void drawProfile(CGContextRef ctx, NSRect rect, const PressureField *field, const float *values, int count, NSString *axis, int palette, BOOL axes) {
    CGFloat left = NSMinX(rect), bottom = NSMinY(rect), right = NSMaxX(rect), top = NSMaxY(rect);
    NSFont *font = [NSFont monospacedSystemFontOfSize:10 weight:NSFontWeightMedium];
    CGContextSetRGBStrokeColor(ctx, 0.24, 0.42, 0.59, 0.46);
    CGContextSetLineWidth(ctx, 0.8);
    if (axes) {
        int tickStep = NSHeight(rect) >= 80 ? 2 : 4;
        for (int tick = 0; tick <= AxisTickLimit; tick += tickStep) {
            CGFloat y = top - NSHeight(rect) * axisFraction(tick);
            line(ctx, CGPointMake(left, y), CGPointMake(right, y));
            label([NSString stringWithFormat:@"%d", tick], NSMakePoint(left - 31, y - 6), font, mutedText());
        }
        line(ctx, CGPointMake(left, bottom), CGPointMake(left, top));
    }

    CGPoint points[MaxColumns];
    for (int i = 0; i < count; i++) {
        points[i] = CGPointMake(left + NSWidth(rect) * i / (count - 1),
                               top - NSHeight(rect) * axisFraction(values[i]));
    }
    CGContextSaveGState(ctx);
    CGContextAddLines(ctx, points, count);
    CGContextAddLineToPoint(ctx, right, top);
    CGContextAddLineToPoint(ctx, left, top);
    CGContextClosePath(ctx);
    CGContextClip(ctx);
    for (int i = 0; i < 60; i++) {
        CGFloat band = NSHeight(rect) * axisFraction(field->peak) / 60;
        CGFloat sample = field->peak * (i + 0.5) / 60;
        fill(ctx, pressureColor(palette, colorFraction(field, sample) * field->colorStrength, 0), 0.84);
        CGContextFillRect(ctx, NSMakeRect(left, top - (i + 1) * band, NSWidth(rect), band + 0.5));
    }
    CGContextRestoreGState(ctx);

    CGContextSetLineJoin(ctx, kCGLineJoinRound);
    CGContextSetLineWidth(ctx, 1.5);
    for (int i = 1; i < count; i++) {
        float sample = fmaxf(values[i - 1], values[i]);
        if (sample <= field->minimum) continue;
        RGB color = pressureColor(palette, colorFraction(field, sample) * field->colorStrength, 0);
        CGContextSetRGBStrokeColor(ctx, MIN(1, color.r + 0.2), MIN(1, color.g + 0.2), MIN(1, color.b + 0.2), 1);
        line(ctx, points[i - 1], points[i]);
    }
    if (axes) {
        label(@"0", NSMakePoint(left, bottom - 15), font, mutedText());
        label(axis, NSMakePoint(right - 6, bottom - 15), font, mutedText());
    }
}

static RGB backgroundColor(uint32_t hex) {
    return (RGB){((hex >> 16) & 255) / 255.0, ((hex >> 8) & 255) / 255.0, (hex & 255) / 255.0};
}

static BOOL usesLightBackground(uint32_t hex) {
    RGB color = backgroundColor(hex);
    return 0.213 * color.r + 0.715 * color.g + 0.072 * color.b > 0.50;
}

static NSColor *backgroundText(uint32_t hex) {
    return usesLightBackground(hex) ? [NSColor colorWithSRGBRed:0.08 green:0.12 blue:0.21 alpha:1] : mutedText();
}

static NSString *viewTitle(PressureView view) {
    switch (view) {
        case PressureViewTop: return L(@"Top view · X / Y");
        case PressureViewFront: return L(@"Front view · X / Pressure");
        case PressureViewSide: return L(@"Side view · Y / Pressure");
        default: return L(@"3D point cloud");
    }
}

static void drawChart(CGContextRef ctx, NSRect box, PressureView view, const PressureField *field, NSSize size,
                      PressureDisplaySettings settings, const RippleWave *waves, int waveCount) {
    card(box, viewTitle(view), backgroundColor(settings.background));
    if (view == PressureViewCloud) {
        NSRect plot = NSMakeRect(NSMinX(box) + 50, NSMinY(box) + 30, NSWidth(box) - 92, NSHeight(box) - 76);
        NSRect viewport = NSMakeRect(NSMinX(box) + 2, NSMinY(box) + 2, NSWidth(box) - 4, NSHeight(box) - 49);
        drawPointCloud(ctx, plot, viewport, field, size, settings, waves, waveCount);
    } else if (view == PressureViewTop) {
        drawTop(ctx, NSMakeRect(NSMinX(box) + 19, NSMinY(box) + 12, NSWidth(box) - 38, NSHeight(box) - 50),
                field, size, settings.palette, settings.axes);
    } else {
        CGFloat leftInset = settings.axes ? 48 : 20;
        CGFloat bottomInset = settings.axes ? 24 : 14;
        NSRect plot = NSMakeRect(NSMinX(box) + leftInset, NSMinY(box) + bottomInset,
                                 NSWidth(box) - leftInset - 20, NSHeight(box) - bottomInset - 41);
        BOOL front = view == PressureViewFront;
        drawProfile(ctx, plot, field, front ? field->front : field->side, front ? field->columns : field->rows,
                    front ? @"X" : @"Y", settings.palette, settings.axes);
    }
}

static void drawDashboard(CGContextRef ctx, NSRect bounds, const PressureField *field, NSSize size,
                          PressureDisplaySettings settings, const PressureRenderedRipple *ripples,
                          int rippleCount, NSTimeInterval now, CGFloat header) {
    const CGFloat gap = 14;
    NSRect content = NSMakeRect(24, 54, NSWidth(bounds) - 48, NSHeight(bounds) - header - 54);
    CGFloat previewWidth = round(NSWidth(content) * 0.30);
    NSRect primary = NSMakeRect(NSMinX(content), NSMinY(content), NSWidth(content) - previewWidth - gap, NSHeight(content));
    RippleWave waves[MaxRipples];
    int waveCount = 0;
    for (int i = rippleCount - 1; settings.ripples && i >= 0 && waveCount < MaxRipples; i--) {
        NSTimeInterval age = now - ripples[i].began;
        if (age >= 0 && age < RippleLifetime) waves[waveCount++] = travelingWave(ripples[i], age);
    }
    drawChart(ctx, primary, settings.primaryView, field, size, settings, waves, waveCount);

    CGFloat previewHeight = floor((NSHeight(content) - gap * 2) / 3);
    NSRect preview = NSMakeRect(NSMaxX(content) - previewWidth, NSMaxY(content) - previewHeight, previewWidth, previewHeight);
    for (int i = 0; i < 3; i++) {
        drawChart(ctx, preview, (PressureView)(PressureViewTop + i), field, size, settings, NULL, 0);
        preview.origin.y -= previewHeight + gap;
    }

    NSFont *font = [NSFont systemFontOfSize:11 weight:NSFontWeightMedium];
    NSString *minimum = field->minimum < 0.0005 ? @"0" : [NSString stringWithFormat:@"%.3f", field->minimum];
    CGFloat rampX = 36 + ceil([minimum sizeWithAttributes:@{NSFontAttributeName: font}].width);
    const int rampWidth = 108;
    for (int i = 0; i < rampWidth; i++) {
        CGFloat pressure = field->colorStrength * i / (rampWidth - 1);
        fill(ctx, pressureColor(settings.palette, pressure, 0), 1);
        CGContextFillRect(ctx, NSMakeRect(rampX + i, 24, 1, 8));
    }
    NSColor *legendColor = backgroundText(settings.background);
    label(minimum, NSMakePoint(24, 21), font, legendColor);
    label([NSString stringWithFormat:L(@"Field peak %.3f · Linear scale · ln(1 + raw pressure)"), field->peak],
          NSMakePoint(rampX + rampWidth + 9, 21), font, legendColor);
}

static BOOL pressureRippleOrigin(TrackpadFrame frame, NSSize size, PressureDisplaySettings settings, CGPoint *origin) {
    PressureField field;
    buildField(&field, frame, size, settings);
    if (field.peak <= 0) return NO;
    *origin = CGPointMake(size.width * (field.peakX / (CGFloat)(field.columns - 1) - 0.5),
                          size.height * (field.peakY / (CGFloat)(field.rows - 1) - 0.5));
    return YES;
}

static CGFloat pressureRippleAmplitude(NSInteger from, NSInteger to) {
    CGFloat amplitude = (MAX(from, to) == 2 ? 0.48 : 0.32) / 3;
    return to > from ? -amplitude : amplitude;
}

static NSArray<NSNumber *> *cameraAngles(void) {
    return @[@5, @10, @15, @20, @25, @30, @45, @60, @75];
}

enum { PreviewHistoryCapacity = 128, RippleHistoryCapacity = 32 };
static const NSTimeInterval DefaultPreviewDelay = 0.1;
static const NSTimeInterval MaximumPreviewDelay = 0.5;
static const NSTimeInterval PreviewWindow = 0.5;

typedef struct {
    PressureRecordedFrame samples[PreviewHistoryCapacity];
    int count;
} PreviewHistory;

typedef struct {
    int identifier;
    int lastIndex;
    double force, x, y, coverage;
} PreviewContact;

static void recordPreviewSample(PreviewHistory *history, TrackpadFrame frame, NSTimeInterval now) {
    const NSTimeInterval retention = MaximumPreviewDelay + PreviewWindow;
    if (history->count && now - history->samples[history->count - 1].seconds > retention) {
        history->count = 0;
    }
    int keep = 0;
    while (keep + 1 < history->count &&
           history->samples[keep + 1].seconds <= now - retention) keep++;
    if (keep == 0 && history->count == PreviewHistoryCapacity) keep = 1;
    if (keep > 0) {
        history->count -= keep;
        memmove(history->samples, history->samples + keep, (size_t)history->count * sizeof(*history->samples));
    }
    history->samples[history->count++] = (PressureRecordedFrame){now, frame};
}

static TrackpadFrame delayedPreview(const PreviewHistory *history, NSTimeInterval end) {
    NSTimeInterval start = end - PreviewWindow;
    PreviewContact contacts[PreviewHistoryCapacity * TrackpadMaxContacts];
    int count = 0;
    for (int i = 0; i + 1 < history->count && history->samples[i].seconds < end; i++) {
        const PressureRecordedFrame *sample = &history->samples[i];
        CGFloat a = (fmax(start, sample->seconds) - start) / PreviewWindow;
        CGFloat b = (fmin(end, history->samples[i + 1].seconds) - start) / PreviewWindow;
        if (b <= a) continue;
        // Integrate a ramp over time, favoring recent samples without weighting faster devices more heavily.
        double weight = b * b - a * a;
        for (int j = 0; j < sample->frame.fingers && j < TrackpadMaxContacts; j++) {
            TrackpadContact touch = sample->frame.contacts[j];
            if (!isfinite(touch.x) || !isfinite(touch.y) || !isfinite(touch.force)) continue;
            int match = 0;
            while (match < count &&
                   (contacts[match].identifier != touch.identifier || contacts[match].lastIndex < i - 1)) match++;
            if (match == count) {
                // After a lift, a reused ID starts a separate trajectory.
                contacts[count++] = (PreviewContact){.identifier = touch.identifier};
            }
            PreviewContact *track = &contacts[match];
            track->lastIndex = i;
            track->coverage += weight;
            track->force += fmaxf(0, touch.force) * weight;
            track->x += touch.x * weight;
            track->y += touch.y * weight;
        }
    }

    TrackpadFrame result = {0};
    for (int i = 0; i < count; i++) {
        PreviewContact sample = contacts[i];
        if (sample.force < 0.001) continue;
        int index = result.fingers;
        if (index == TrackpadMaxContacts) {
            index = 0;
            for (int j = 1; j < result.fingers; j++) {
                if (result.contacts[j].force < result.contacts[index].force) index = j;
            }
            if (sample.force <= result.contacts[index].force) continue;
        } else {
            result.fingers++;
        }
        // Use weight from the full window for force so a touch fades in and out at its own position.
        result.contacts[index] = (TrackpadContact){sample.x / sample.coverage, sample.y / sample.coverage,
                                                   sample.force, sample.identifier};
    }
    return result;
}

static CGFloat settleValue(CGFloat target, CGFloat previous, CGFloat gain) {
    CGFloat delta = target - previous;
    return fabs(delta) < 0.0002 ? target : previous + delta * gain;
}

static NSTimeInterval previewTime(PressureDisplaySettings settings, NSTimeInterval now) {
    return now - (settings.temporalSmoothing ? settings.previewDelay : 0);
}

@implementation PressureMap {
    PressureField _field;
    TrackpadFrame _previous;
    NSTextField *_readout;
    PressureDisplaySettings _settings;
    NSButton *_settingsButton;
    NSButton *_recordButton;
    NSButton *_exportButton;
    NSPopover *_settingsPopover;
    NSSlider *_delaySlider;
    NSTextField *_delayValue;
    NSTextField *_radiusValue;
    BOOL _exporting;
    NSSize _sensorSize;
    PressureRenderedRipple _ripples[RippleHistoryCapacity];
    int _rippleCount;
    BOOL _hadVisibleRipples;
    TrackpadFrame _lastPressedFrame;
    NSTimeInterval _lastPressedTime;
    PreviewHistory _previewHistory;
    NSTimeInterval _lastTemporalUpdate;
    float _temporalColors[MaxRows][MaxColumns];
    CGFloat _temporalFocusX;
    CGFloat _temporalFocusY;
    CGFloat _temporalFocusPressure;
    CGFloat _temporalColorStrength;
}

- (instancetype)initWithFrame:(NSRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    _previous.fingers = -2;
    _sensorSize = sensorSizeCentimeters();
    self.pressureConfiguration = [[NSPressureConfiguration alloc] initWithPressureBehavior:NSPressureBehaviorPrimaryDeepClick];
    _readout = [NSTextField labelWithString:@""];
    _readout.font = [NSFont monospacedDigitSystemFontOfSize:13 weight:NSFontWeightMedium];
    _readout.textColor = mutedText();
    _readout.frame = NSMakeRect(24, NSHeight(frame) - 77, NSWidth(frame) - 48, 20);
    _readout.autoresizingMask = NSViewWidthSizable | NSViewMinYMargin;
    [self addSubview:_readout];

    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    _settings = (PressureDisplaySettings){
        .palette = (int)MIN(3, MAX(0, [defaults integerForKey:@"pressurePalette"])),
        .density = [defaults objectForKey:@"pressureDensity"] ? (int)MIN(2, MAX(0, [defaults integerForKey:@"pressureDensity"])) : 1,
        .angle = (int)[defaults integerForKey:@"pressureAngle"],
        .primaryView = (PressureView)MIN(3, MAX(0, [defaults integerForKey:@"pressurePrimaryView"])),
        .below = [defaults boolForKey:@"pressureCameraBelow"],
        .cameraAcrossY = [defaults boolForKey:@"pressureCameraAcrossY"],
        .ripples = ![defaults objectForKey:@"pressureRipples"] || [defaults boolForKey:@"pressureRipples"],
        .axes = [defaults boolForKey:@"pressureAxes"],
        .temporalSmoothing = [defaults boolForKey:@"pressureTemporalSmoothing"],
        .previewDelay = [defaults objectForKey:@"pressurePreviewDelay"] ?
            fmin(MaximumPreviewDelay, fmax(0, [defaults doubleForKey:@"pressurePreviewDelay"])) : DefaultPreviewDelay,
        .radiusPercent = [defaults objectForKey:@"pressureRadiusPercent"] ?
            (int)MIN(MaxRadiusPercent, MAX(MinRadiusPercent, [defaults integerForKey:@"pressureRadiusPercent"])) : DefaultRadiusPercent,
        .background = (uint32_t)[defaults integerForKey:@"pressureBackground"] & 0xffffff
    };
    if (![cameraAngles() containsObject:@(_settings.angle)]) _settings.angle = 20;
    _readout.textColor = backgroundText(_settings.background);
    buildField(&_field, (TrackpadFrame){0}, _sensorSize, _settings);
    _temporalFocusX = 0.5;
    _temporalFocusY = 0.5;

    _settingsButton = [self toolbarButton:L(@"Settings…") action:@selector(showSettings:) width:88 offset:24];
    _exportButton = [self toolbarButton:L(@"Export…") action:@selector(exportRecording:) width:88 offset:118];
    _recordButton = [self toolbarButton:L(@"Record") action:@selector(toggleRecording:) width:124 offset:212];
    _exportButton.enabled = NO;
    _recordButton.enabled = NO;
    return self;
}

- (BOOL)isOpaque { return YES; }

- (NSButton *)toolbarButton:(NSString *)title action:(SEL)action width:(CGFloat)width offset:(CGFloat)offset {
    NSButton *button = [NSButton buttonWithTitle:title target:self action:action];
    button.frame = NSMakeRect(NSWidth(self.bounds) - width - offset, NSHeight(self.bounds) - 57, width, 30);
    button.autoresizingMask = NSViewMinXMargin | NSViewMinYMargin;
    button.appearance = [NSAppearance appearanceNamed:usesLightBackground(_settings.background) ?
                         NSAppearanceNameAqua : NSAppearanceNameDarkAqua];
    [self addSubview:button];
    return button;
}

- (void)setRecording:(PressureRecording *)recording {
    _recording = recording;
    _exportButton.enabled = recording.frameCount > 0 && !_exporting;
}

- (void)updateRecordingActive:(BOOL)active available:(BOOL)available {
    _recordButton.title = active ? L(@"Stop Recording") : L(@"Record");
    _recordButton.enabled = active || available;
    _exportButton.enabled = !active && !_exporting && self.recording.frameCount > 0;
}

- (void)toggleRecording:(id)sender {
    if (self.recordAction) self.recordAction();
}

- (void)exportRecording:(id)sender {
    PressureRecording *recording = self.recording;
    if (!recording.frameCount || _exporting) return;
    NSSavePanel *panel = NSSavePanel.savePanel;
    panel.canCreateDirectories = YES;
    panel.allowsOtherFileTypes = NO;
    panel.allowedFileTypes = @[@"jsonl"];
    panel.nameFieldStringValue = @"pressure-recording.jsonl";
    panel.prompt = L(@"Export");
    panel.message = L(@"Choose where to save the raw pressure recording.");
    [panel beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse result) {
        if (result != NSModalResponseOK || !panel.URL) return;
        self->_exporting = YES;
        self->_exportButton.enabled = NO;
        self->_exportButton.title = L(@"Exporting…");
        NSURL *url = panel.URL;
        [recording exportToURL:url completion:^(NSError *error) {
            self->_exporting = NO;
            self->_exportButton.title = L(@"Export…");
            self->_exportButton.enabled = self.recording.frameCount > 0;
            if (!error) {
                [NSWorkspace.sharedWorkspace activateFileViewerSelectingURLs:@[url]];
            } else {
                NSAlert *alert = [NSAlert alertWithError:error];
                if (self.window.isVisible) [alert beginSheetModalForWindow:self.window completionHandler:nil];
                else [alert runModal];
            }
        }];
    }];
}

- (void)addSetting:(NSString *)title choices:(NSArray<NSString *> *)choices selected:(NSInteger)selected
                 tag:(NSInteger)tag y:(CGFloat)y to:(NSView *)content {
    NSTextField *label = [NSTextField labelWithString:title];
    label.frame = NSMakeRect(16, y, 124, 22);
    [content addSubview:label];
    NSPopUpButton *popup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(142, y - 3, 188, 27) pullsDown:NO];
    [popup addItemsWithTitles:choices];
    [popup selectItemAtIndex:selected];
    popup.tag = tag;
    popup.accessibilityLabel = title;
    popup.target = self;
    popup.action = @selector(settingChanged:);
    [content addSubview:popup];
}

typedef NS_ENUM(NSInteger, PressureSetting) {
    PressureSettingPalette, PressureSettingView, PressureSettingSide, PressureSettingDirection, PressureSettingAngle, PressureSettingDensity
};

- (void)showSettings:(NSButton *)sender {
    if (_settingsPopover.isShown) {
        [_settingsPopover performClose:nil];
        return;
    }
    if (!_settingsPopover) {
        _settingsPopover = [NSPopover new];
        _settingsPopover.behavior = NSPopoverBehaviorTransient;
        _settingsPopover.contentViewController = [NSViewController new];
        NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 344, 405)];
        _settingsPopover.contentViewController.view = content;
        [self addSetting:L(@"Pressure palette") choices:@[L(@"Lavender"), L(@"Mint"), L(@"Amber"), L(@"Rose")]
                 selected:_settings.palette tag:PressureSettingPalette y:370 to:content];
        [self addSetting:L(@"Main view") choices:@[L(@"3D point cloud"), L(@"Top view"), L(@"Front view"), L(@"Side view")]
                 selected:_settings.primaryView tag:PressureSettingView y:339 to:content];
        [self addSetting:L(@"Camera side") choices:@[L(@"Above"), L(@"Below")]
                 selected:_settings.below tag:PressureSettingSide y:308 to:content];

        [self addSetting:L(@"Camera direction") choices:@[L(@"Perpendicular to X"), L(@"Perpendicular to Y")]
                 selected:_settings.cameraAcrossY tag:PressureSettingDirection y:277 to:content];

        NSMutableArray<NSString *> *angles = [NSMutableArray array];
        for (NSNumber *angle in cameraAngles()) [angles addObject:[NSString stringWithFormat:@"%@°", angle]];
        [self addSetting:L(@"Camera angle") choices:angles selected:[cameraAngles() indexOfObject:@(_settings.angle)]
                      tag:PressureSettingAngle y:246 to:content];
        [self addSetting:L(@"Point density") choices:@[@"45 × 31", @"90 × 62", @"120 × 83"]
                 selected:_settings.density tag:PressureSettingDensity y:215 to:content];

        NSTextField *radius = [NSTextField labelWithString:L(@"Influence radius")];
        radius.frame = NSMakeRect(16, 184, 122, 22);
        [content addSubview:radius];
        NSSlider *radiusSlider = [NSSlider sliderWithValue:_settings.radiusPercent minValue:MinRadiusPercent
                                                maxValue:MaxRadiusPercent target:self action:@selector(radiusChanged:)];
        radiusSlider.frame = NSMakeRect(142, 185, 120, 22);
        radiusSlider.continuous = YES;
        radiusSlider.accessibilityLabel = radius.stringValue;
        [content addSubview:radiusSlider];
        _radiusValue = [NSTextField labelWithString:[self radiusDescription]];
        _radiusValue.alignment = NSTextAlignmentRight;
        _radiusValue.font = [NSFont monospacedDigitSystemFontOfSize:12 weight:NSFontWeightRegular];
        _radiusValue.frame = NSMakeRect(265, 184, 65, 22);
        [content addSubview:_radiusValue];

        NSButton *ripples = [NSButton checkboxWithTitle:L(@"Show ripples") target:self action:@selector(ripplesChanged:)];
        ripples.frame = NSMakeRect(16, 152, 282, 25);
        ripples.state = _settings.ripples ? NSControlStateValueOn : NSControlStateValueOff;
        [content addSubview:ripples];
        NSButton *axes = [NSButton checkboxWithTitle:L(@"Show axes") target:self action:@selector(axesChanged:)];
        axes.frame = NSMakeRect(16, 121, 282, 25);
        axes.state = _settings.axes ? NSControlStateValueOn : NSControlStateValueOff;
        [content addSubview:axes];
        NSButton *smoothing = [NSButton checkboxWithTitle:L(@"Temporal smoothing") target:self
                                                   action:@selector(smoothingChanged:)];
        smoothing.frame = NSMakeRect(16, 90, 282, 25);
        smoothing.state = _settings.temporalSmoothing ? NSControlStateValueOn : NSControlStateValueOff;
        [content addSubview:smoothing];
        NSTextField *delay = [NSTextField labelWithString:L(@"Preview delay")];
        delay.frame = NSMakeRect(16, 58, 122, 22);
        [content addSubview:delay];
        _delaySlider = [NSSlider sliderWithValue:_settings.previewDelay minValue:0 maxValue:MaximumPreviewDelay
                                         target:self action:@selector(delayChanged:)];
        _delaySlider.frame = NSMakeRect(142, 59, 120, 22);
        _delaySlider.continuous = YES;
        _delaySlider.accessibilityLabel = delay.stringValue;
        [content addSubview:_delaySlider];
        _delayValue = [NSTextField labelWithString:@""];
        _delayValue.alignment = NSTextAlignmentRight;
        _delayValue.font = [NSFont monospacedDigitSystemFontOfSize:12 weight:NSFontWeightRegular];
        _delayValue.frame = NSMakeRect(265, 58, 65, 22);
        [content addSubview:_delayValue];
        [self updateDelayControls];
        NSTextField *background = [NSTextField labelWithString:L(@"Background color")];
        background.frame = NSMakeRect(16, 21, 122, 22);
        [content addSubview:background];
        NSColorWell *color = [[NSColorWell alloc] initWithFrame:NSMakeRect(143, 16, 64, 30)];
        RGB rgb = backgroundColor(_settings.background);
        color.color = [NSColor colorWithSRGBRed:rgb.r green:rgb.g blue:rgb.b alpha:1];
        color.accessibilityLabel = background.stringValue;
        color.target = self;
        color.action = @selector(backgroundChanged:);
        [content addSubview:color];
    }
    [_settingsPopover showRelativeToRect:sender.bounds ofView:sender preferredEdge:NSRectEdgeMinY];
}

- (void)settingChanged:(NSPopUpButton *)popup {
    NSInteger choice = popup.indexOfSelectedItem;
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    switch ((PressureSetting)popup.tag) {
        case PressureSettingPalette:
            _settings.palette = (int)choice;
            [defaults setInteger:choice forKey:@"pressurePalette"];
            break;
        case PressureSettingView:
            _settings.primaryView = (PressureView)choice;
            [defaults setInteger:choice forKey:@"pressurePrimaryView"];
            break;
        case PressureSettingSide:
            _settings.below = choice == 1;
            [defaults setBool:_settings.below forKey:@"pressureCameraBelow"];
            break;
        case PressureSettingDirection:
            _settings.cameraAcrossY = choice == 1;
            [defaults setBool:_settings.cameraAcrossY forKey:@"pressureCameraAcrossY"];
            break;
        case PressureSettingAngle:
            _settings.angle = cameraAngles()[choice].intValue;
            [defaults setInteger:_settings.angle forKey:@"pressureAngle"];
            break;
        case PressureSettingDensity:
            _settings.density = (int)choice;
            [defaults setInteger:choice forKey:@"pressureDensity"];
            buildField(&_field, _previous, _sensorSize, _settings);
            memset(_temporalColors, 0, sizeof(_temporalColors));
            _previous.fingers = -2;
            break;
    }
    self.needsDisplay = YES;
}

- (void)ripplesChanged:(NSButton *)button {
    _settings.ripples = button.state == NSControlStateValueOn;
    [NSUserDefaults.standardUserDefaults setBool:_settings.ripples forKey:@"pressureRipples"];
    [self resetRipples];
}

- (void)axesChanged:(NSButton *)button {
    _settings.axes = button.state == NSControlStateValueOn;
    [NSUserDefaults.standardUserDefaults setBool:_settings.axes forKey:@"pressureAxes"];
    self.needsDisplay = YES;
}

- (void)smoothingChanged:(NSButton *)button {
    _settings.temporalSmoothing = button.state == NSControlStateValueOn;
    [NSUserDefaults.standardUserDefaults setBool:_settings.temporalSmoothing forKey:@"pressureTemporalSmoothing"];
    [self updateDelayControls];
    [self resetTemporalPreview];
    [self resetRipples];
    _previous.fingers = -2;
    self.needsDisplay = YES;
}

- (void)delayChanged:(NSSlider *)slider {
    _settings.previewDelay = round(slider.doubleValue * 100) / 100;
    [NSUserDefaults.standardUserDefaults setDouble:_settings.previewDelay forKey:@"pressurePreviewDelay"];
    [self updateDelayControls];
    self.needsDisplay = YES;
}

- (void)updateDelayControls {
    _delaySlider.enabled = _settings.temporalSmoothing;
    _delaySlider.doubleValue = _settings.previewDelay;
    _delayValue.stringValue = [NSString localizedStringWithFormat:L(@"%.2f s"), _settings.previewDelay];
}

- (NSString *)radiusDescription {
    return [NSString localizedStringWithFormat:L(@"%.2f cm"), DefaultPressureRadiusCM * _settings.radiusPercent / 100.0];
}

- (void)radiusChanged:(NSSlider *)slider {
    _settings.radiusPercent = (int)lround(slider.doubleValue / RadiusStep) * RadiusStep;
    [NSUserDefaults.standardUserDefaults setInteger:_settings.radiusPercent forKey:@"pressureRadiusPercent"];
    slider.integerValue = _settings.radiusPercent;
    _radiusValue.stringValue = [self radiusDescription];
    buildField(&_field, _previous, _sensorSize, _settings);
    if (_settings.temporalSmoothing) [self updateTemporalAppearance:NSProcessInfo.processInfo.systemUptime];
    self.needsDisplay = YES;
}

- (void)backgroundChanged:(NSColorWell *)well {
    NSColor *color = [well.color colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    if (!color) return;
    _settings.background = ((uint32_t)lround(color.redComponent * 255) << 16) |
                           ((uint32_t)lround(color.greenComponent * 255) << 8) |
                           (uint32_t)lround(color.blueComponent * 255);
    [NSUserDefaults.standardUserDefaults setInteger:_settings.background forKey:@"pressureBackground"];
    _readout.textColor = backgroundText(_settings.background);
    NSAppearance *appearance = [NSAppearance appearanceNamed:usesLightBackground(_settings.background) ?
                                NSAppearanceNameAqua : NSAppearanceNameDarkAqua];
    for (NSButton *button in @[_settingsButton, _recordButton, _exportButton]) button.appearance = appearance;
    self.needsDisplay = YES;
}

- (void)resetRipples {
    if (_rippleCount > 0) self.needsDisplay = YES;
    _rippleCount = 0;
    _hadVisibleRipples = NO;
    _lastPressedTime = 0;
}

- (void)resetTemporalPreview {
    _previewHistory.count = 0;
    _lastTemporalUpdate = 0;
    _temporalFocusX = 0.5;
    _temporalFocusY = 0.5;
    _temporalFocusPressure = 0;
    _temporalColorStrength = 0;
    memset(_temporalColors, 0, sizeof(_temporalColors));
    _field.temporalColors = NULL;
}

- (void)animateStageFrom:(NSInteger)previous to:(NSInteger)stage frame:(TrackpadFrame)frame {
    if (!_settings.ripples || stage == previous) return;
    NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    CGPoint origin;
    if (!pressureRippleOrigin(frame, _sensorSize, _settings, &origin) &&
        (stage > previous || now - _lastPressedTime > 0.28 ||
         !pressureRippleOrigin(_lastPressedFrame, _sensorSize, _settings, &origin))) return;

    if (_rippleCount == RippleHistoryCapacity) {
        memmove(_ripples, _ripples + 1, (RippleHistoryCapacity - 1) * sizeof(*_ripples));
        _rippleCount--;
    }
    _ripples[_rippleCount++] = (PressureRenderedRipple){origin.x, origin.y, now, pressureRippleAmplitude(previous, stage)};
    self.needsDisplay = YES;
}

- (void)updateTemporalAppearance:(NSTimeInterval)now {
    CGFloat delta = _lastTemporalUpdate > 0 ? now - _lastTemporalUpdate : 1.0 / 30;
    _lastTemporalUpdate = now;
    CGFloat gain = 1 - exp(-delta / 0.11);
    CGFloat focusX = _field.peak > 0 ? _field.peakX / (CGFloat)(_field.columns - 1) : 0.5;
    CGFloat focusY = _field.peak > 0 ? _field.peakY / (CGFloat)(_field.rows - 1) : 0.5;
    CGFloat targetStrength = _field.peak > _field.minimum ? 1 : 0;
    CGFloat nextX = settleValue(focusX, _temporalFocusX, gain);
    CGFloat nextY = settleValue(focusY, _temporalFocusY, gain);
    CGFloat nextPressure = settleValue(_field.peak, _temporalFocusPressure, gain);
    CGFloat nextStrength = settleValue(targetStrength, _temporalColorStrength, gain);
    BOOL changed = nextX != _temporalFocusX || nextY != _temporalFocusY || nextPressure != _temporalFocusPressure || nextStrength != _temporalColorStrength;
    _field.focusX = _temporalFocusX = nextX;
    _field.focusY = _temporalFocusY = nextY;
    _field.focusPressure = _temporalFocusPressure = nextPressure;
    _field.colorStrength = _temporalColorStrength = nextStrength;
    for (int y = 0; y < _field.rows; y++) {
        for (int x = 0; x < _field.columns; x++) {
            float current = _temporalColors[y][x];
            float next = (float)settleValue(colorFraction(&_field, _field.values[y][x]), current, gain);
            changed |= next != current;
            _temporalColors[y][x] = next;
        }
    }
    _field.temporalColors = _temporalColors;
    if (changed) self.needsDisplay = YES;
}

- (void)showFrame:(TrackpadFrame)frame unavailable:(NSString *)message {
    NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    NSTimeInterval displayedAt = previewTime(_settings, now);
    if (message) {
        frame = (TrackpadFrame){.fingers = -1};
        [self resetRipples];
        [self resetTemporalPreview];
    } else {
        for (int i = 0; i < frame.fingers && i < TrackpadMaxContacts; i++) {
            if (frame.contacts[i].force > 0) {
                _lastPressedFrame = frame;
                _lastPressedTime = now;
                break;
            }
        }
        if (_settings.temporalSmoothing) {
            recordPreviewSample(&_previewHistory, frame, now);
            frame = delayedPreview(&_previewHistory, displayedAt);
        }
    }
    BOOL changed = frame.fingers != _previous.fingers ||
        (frame.fingers > 0 && memcmp(frame.contacts, _previous.contacts, sizeof(frame.contacts)) != 0);
    if (changed) {
        _previous = frame;
        int strongest = buildField(&_field, frame, _sensorSize, _settings);
        if (_field.count > 0) {
            TrackpadContact peak = _field.contacts[strongest];
            NSString *format = _settings.temporalSmoothing ?
                L(@"Contacts %d   ·   Smoothed peak %.0f → %.3f   ·   X %.2f   Y %.2f") :
                L(@"Contacts %d   ·   Peak touch %.0f raw → %.3f   ·   X %.2f   Y %.2f");
            _readout.stringValue = [NSString stringWithFormat:format, _field.count, peak.force,
                                    sampledPressure(peak.force), peak.x, peak.y];
        }
        self.needsDisplay = YES;
    }

    if (_settings.temporalSmoothing && !message) [self updateTemporalAppearance:now];
    int remaining = 0;
    BOOL visibleRipples = NO;
    for (int i = 0; i < _rippleCount; i++) {
        NSTimeInterval began = _ripples[i].began;
        if (now - began < RippleLifetime + MaximumPreviewDelay) _ripples[remaining++] = _ripples[i];
        NSTimeInterval age = displayedAt - began;
        visibleRipples |= age >= 0 && age < RippleLifetime;
    }
    _rippleCount = remaining;
    if (visibleRipples || _hadVisibleRipples) self.needsDisplay = YES;
    _hadVisibleRipples = visibleRipples;
    if (_field.count == 0) {
        NSString *status = message ?: (frame.fingers == 0 ? L(@"Touch the trackpad to see pressure and position.") :
                                                            L(@"Waiting for a valid trackpad frame."));
        if (![_readout.stringValue isEqualToString:status]) _readout.stringValue = status;
    }
}

- (void)drawRect:(NSRect)dirtyRect {
    CGContextRef ctx = NSGraphicsContext.currentContext.CGContext;
    NSRect bounds = self.bounds;
    RGB background = backgroundColor(_settings.background);
    fill(ctx, background, 1);
    CGContextFillRect(ctx, bounds);

    NSColor *titleColor = usesLightBackground(_settings.background) ? backgroundText(_settings.background) :
        [NSColor colorWithSRGBRed:0.91 green:0.96 blue:1 alpha:1];
    label(L(@"Trackpad Pressure"), NSMakePoint(24, NSHeight(bounds) - 55),
          [NSFont systemFontOfSize:28 weight:NSFontWeightSemibold], titleColor);
    drawDashboard(ctx, bounds, &_field, _sensorSize, _settings, _ripples, _rippleCount,
                  previewTime(_settings, NSProcessInfo.processInfo.systemUptime), 91);
}
@end

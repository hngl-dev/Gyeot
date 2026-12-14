import MetalKit
import QuartzCore
import SwiftUI

enum Season: Int, CaseIterable, Identifiable {
    case clear, snow, rain, petals, fireflies, sun
    var id: Int { rawValue }
    var title: String { ["끄기", "눈", "비", "벚꽃", "반딧불", "햇살"][rawValue] }
    var symbol: String { ["circle.slash", "snowflake", "cloud.rain", "camera.macro", "sparkles", "sun.max"][rawValue] }
}

// 입력창 위의 낙하 거리는 112pt로 유지하고 양쪽 테두리는 각 창의 실제 크기에 맞춥니다.
struct WeatherLayout {
    let side: CGFloat
    let bottom: CGFloat
    let radius: CGFloat
    static let quick = WeatherLayout(side: 37, bottom: 98, radius: 31)
    static let session = WeatherLayout(side: 22, bottom: 14, radius: 23)
}

enum WeatherSource {
    static let metal = #"""
        #include <metal_stdlib>
        using namespace metal;
        struct V { float4 position [[position]]; float2 uv; };
        vertex V vertexMain(uint id [[vertex_id]]) {
            float2 xy=float2((id<<1)&2,id&2);
            V v;v.position=float4(xy*2.-1.,0,1);v.uv=float2(xy.x,1.-xy.y);return v;
        }
        float hash(float p) {p=fract(p*.1031);p*=p+33.33;p*=p+p;return fract(p);}
        float h2(float2 p){float3 a=fract(float3(p.xyx)*float3(.1031,.11369,.13787));a+=dot(a,a.yzx+19.19);return fract((a.x+a.y)*a.z);}
        float noise(float2 p){float2 i=floor(p),f=fract(p);f=f*f*(3.-2.*f);return mix(mix(h2(i),h2(i+float2(1,0)),f.x),mix(h2(i+float2(0,1)),h2(i+1.),f.x),f.y);}
        float sat(float x){return clamp(x,0.f,1.f);}
        float sq(float x){return x*x;}
        float gauss(float2 p){return exp(-dot(p,p));}
        float2 rot(float2 p,float a){float s=sin(a),c=cos(a);return float2(c*p.x-s*p.y,s*p.x+c*p.y);}
        float4 col(float3 c,float alpha){float a=sat(alpha);return float4(c*a,a);}
        float4 over(float4 base,float4 obj){return obj+base*(1.-obj.a);}
        // 두 창의 가운데에 같은 입자가 지나도록 원래 장면의 중심을 공통 기준으로 씁니다.
        struct Box {float halfWidth, bottom, radius;};
        float roof(float x, Box box){
            float d=max(0.,abs(x-295.)-box.halfWidth+box.radius);
            return 112.+box.radius-sqrt(max(0.,sq(box.radius)-d*d));
        }
        float sdf(float2 p, Box box){
            float h=(box.bottom-112.)*.5;
            float2 q=abs(p-float2(295.,112.+h))-float2(box.halfWidth,h)+box.radius;
            return length(max(q,0.))+min(max(q.x,q.y),0.)-box.radius;
        }
        float ridge(float x,float t,Box box){
            float m=1.3+3.6*noise(float2(.023*x,1.+.084*t))+2.1*noise(float2(x*.105,t*.075));
            // 가장자리가 먼저 녹고, 각 구간에서 새 눈이 천천히 덮입니다.
            float gap=box.halfWidth-abs(x-295.);
            float thaw=(1.-smoothstep(0.,1.5*box.radius,gap))*(.5+.5*sin(t*.31+.08*x));
            return roof(x,box)-m*(.78+.28*noise(float2(x*.063,t*.17)))*(1.-.82*thaw)*smoothstep(-2.,box.radius-4.,gap);
        }
        // 초점 거리별 결정의 가지와 빛 번짐
        float flake(float2 q,float a,float blur){
            float radius=length(q);
            float ang=abs(fract(atan2(q.y,q.x)*.95492966+a)*2.-1.)*.523599;
            float2 f=radius*float2(cos(ang),sin(ang));
            float branches=min(abs(f.y-f.x+.36),abs(f.y-f.x+.63))+.07*smoothstep(.15,.28,f.y);
            float d=min(f.y,branches);
            float arms=(1.-smoothstep(.035,.112+blur,d))*(1.-smoothstep(.76,1.+blur,radius));
            return max(arms,exp(-radius*radius*13.));
        }
        float4 snow(float2 p,float t,float power,Box box){
            float4 c=0.;

            for(int layer=0;layer<5;layer++){
                float l=float(layer);
                float gust=t-.115*l;
                float wind=11.*sin(.77*gust)+4.*sin(gust*1.83)+3.*cos(gust*.32);
                float size=16.+7.2*l;
                float2 uv=float2(p.x+wind*(.18+.21*l)+sin(p.y*.027+t*(.6+.1*l)+l*3.)*(2.+l*1.6),p.y-t*(12.+l*8.7))/size;
                uv+=l*23.89;
                float2 cell=floor(uv);
                float seed=h2(cell+31.1);
                float2 offset=float2(h2(cell),h2(cell+11.1));
                float2 diff=(fract(uv)-.21-offset*.58)*size;
                diff.x+=.085*size*sin(t*(1.+seed)+seed*32.);
                float r=(.42+l*.34)*(.54+seed*.95);
                float2 q=diff/r;
                float d2=dot(q,q);
                float b=(l==4.)?.74:.16;
                float alpha=exp(-d2*(1.28-b))*(.4+l*.1);
                if(l==3. && seed>.55 && d2<4.)alpha=flake(q*.54,t*.29+seed,.08)*.94;
                if(l==4.)alpha=(exp(-d2*.37)*.31+exp(-d2*1.1)*.29)*(.65+.35*sin(t*.64+seed*72.));
                alpha*=smoothstep(.02,.09,power)*smoothstep(seed-.12,seed+.15,power*.91+.15);
                c=over(c,col(mix(float3(.67,.84,1),float3(1),seed),alpha));
            }
            c*=smoothstep(1.,21.,p.y)*(1.-smoothstep(112.,126.,p.y));
            float gap=box.halfWidth-abs(p.x-295.);
            if(p.y>96. && p.y<145. && gap>0.){
                float crest=ridge(p.x,t,box),dist=p.y-crest;
                // 크기가 다른 창에서도 같은 반 포인트 격자에 결정을 고정합니다.
                float speck=h2(floor(p*2.+.001));
                float w=smoothstep(0.,8.,gap);
                float a=smoothstep(-.8,.45,dist+speck*.55)*(1.-smoothstep(0.,3.1,p.y-roof(p.x,box)))*w;
                float grad=sat(.91-.086*dist+speck*.14+.07*sin(p.x*1.04));
                float3 ice=mix(float3(.39,.63,.85),float3(.99,1.,1.),grad);
                c=over(c,col(float3(.4,.72,1.),.20*exp(-sq(dist*.15))*w));
                c=over(c,col(ice,a));
                float glint=pow(max(0.,sin(4.*t+p.x*.51)),30.)*step(.91,speck)*a;
                c=over(c,col(float3(1.),glint));
            }
            return c;
        }
        // 물방울 곡면에 반사되는 하늘과 바닥의 빛
        float4 bead(float2 q,float alpha,float elong){
            q.y/=elong;float d=length(q);if(d>=1.42)return 0.;
            float z=sqrt(max(.0,1.-d*d));
            float3 n=normalize(float3(q.x,-q.y,z+.001));
            float3 r=reflect(float3(0,0,-1),n);
            float fres=pow(1.-z,2.4);
            float horizon=smoothstep(-.4,.5,r.y);
            float3 sky=mix(float3(.04,.11,.18),float3(.69,.91,1.),horizon);
            float glint=pow(sat(dot(n,normalize(float3(-.33,.52,.75)))),68.);
            float caustic=gauss((q-float2(.1,.62))*float2(2.3,5.3));
            float shade=exp(-sq((length(q-float2(.04,.21))-1.)*5.));
            float4 c=col(float3(.015,.064,.12),shade*.44*alpha);
            float3 water=sky*(.75+fres*.46)+float3(glint*1.55+caustic*.73)+fres*.27;
            return over(c,col(water,(.31+fres*.56+glint+.6*caustic)*(1.-smoothstep(.86,1.04,d))*alpha));
        }
        float4 rain(float2 p,float t,float power,Box box){
            float4 c=0.;
            float slant=.12+.047*sin(t*.8);
            if(p.y<140.){
                for(int i=0;i<4;i++){
                    float l=float(i),v=215.+l*103.;
                    float x=p.x+p.y*slant;
                    float cell=floor(x/(7.+l*5.));
                    float n=hash(cell+13.36*l+1.);
                    float width=7.+l*5.;
                    float center=(cell+.16+n*.65)*width;
                    float dx=x-center,landX=center-112.*slant;
                    float height=roof(landX,box);
                    float phase=fract(t*(v+n*58.)/220.+hash(n*80.+.2));
                    float head=phase*220.-25.;
                    float len=6.+l*5.7+5.*n;
                    float intensity=sat(power*1.65-.45*n);
                    float thick=.23+l*.12;
                    float line=exp(-sq(dx/thick))*smoothstep(0.,len,len+p.y-head)*(1.-smoothstep(0.,2.,p.y-head));
                    line*=1.-smoothstep(height-1.,height+1.,p.y);
                    c=over(c,col(float3(.76,.91,1),line*(.22+.14*l)*intensity));
                    float time=(head-height)/(v+n*58.);
                    if(time>0. && time<.21 && abs(landX-295.)<box.halfWidth-9.){
                        float2 d=p-float2(landX,height);
                        float ring=abs(length(d*float2(.54,3.6))-time*33.);
                        float splash=exp(-ring*ring*3.)*exp(-time*11.);
                        for(int j=-1;j<2;j+=2){
                            float2 arc=float2(float(j)*time*(32.+n*22.), time*(time*620.-(88.+55.*n)));
                            splash+=gauss((d-arc)*float2(1.65,1.38))*(1.-sat(time*6.2));
                        }
                        c=over(c,col(float3(.72,.9,1.),splash*.85*intensity));
                    }
                }
                c*=smoothstep(0.,25.,p.y);
            }
            float edge=sdf(p,box);
            float gap=box.halfWidth-abs(p.x-295.);
            if(abs(edge)<14. && gap>-9.){
                float s=1.-smoothstep(.3,1.5,abs(edge+.4));
                c=over(c,col(float3(.76,.93,1),s*(.4+.37*noise(float2(.14*p.x,t*.6)))));
                float2 g=p/float2(7.4,8.);
                float2 key=floor(g);float seed=h2(key);
                float2 d=(fract(g)-.31-.38*float2(seed,h2(key+.5)))*7.9;
                float size=(.42+1.45*seed)*(.84+.12*sin(t*1.7+seed*37.));
                float mask=(1.-smoothstep(6.,11.,abs(edge+1.)))*smoothstep(.22,.55,h2(key+32.));
                c=over(c,bead(d/size,mask*sat(.4+power),1.13));
                if(gap<17.){
                    for(int j=0;j<3;j++){
                        // 두 물방울이 표면 장력으로 붙은 뒤 하나의 물줄기가 됩니다.
                        float k=float(j);
                        float phase=fract(t/(5.4+.56*k)+k*.38+(p.x>295.? .44:.0));
                        float y0=113.+box.radius+k*8.3;
                        float x0=295.-box.halfWidth+3.5+k*3.;
                        float end=box.bottom-box.radius*.68;
                        if(y0+8.>end)continue;
                        float merge=smoothstep(.155,.29,phase);
                        float slide=sat((phase-.28)/.72);
                        float y=y0+merge*6.7+pow(slide,2.2)*(end-y0);
                        float x=x0+1.25*sin(.16*y+k)+.45*sin(.43*y);
                        if(p.x>295.)x=590.-x;
                        float ca=smoothstep(.01,.11,phase)*(1.-smoothstep(.91,1.,phase));
                        float trailX=x0+1.25*sin(.16*p.y+k)+.45*sin(.43*p.y);
                        if(p.x>295.)trailX=590.-trailX;
                        float trail=exp(-sq((p.x-trailX)*1.06))*smoothstep(.0,4.,y-p.y)*(1.-smoothstep(5.,31.,y-p.y))*smoothstep(y0+4.,y0+9.,p.y);
                        c=over(c,col(float3(.67,.87,.98),trail*.28*ca));
                        float r0=1.48+.6*smoothstep(.04,.21,phase)+slide*1.38;
                        float r1=1.85;
                        float transfer=smoothstep(.19,.29,phase);
                        float radius=pow(r0*r0*r0+r1*r1*r1*transfer,1./3.);
                        float other=max(.03,r1*pow(1.-transfer,1./3.));
                        float2 q=(p-float2(x,y))/radius;
                        float2 q1=(p-float2(x+1.1*(1.-merge),y0+6.7))/other;
                        float alpha=ca*sat(power*1.55);
                        c=over(c,bead(q1,alpha*(1.-transfer),1.04));
                        c=over(c,bead(q,alpha,1.03+.64*slide+.21*sin(merge*3.14)));

                    }
                }
            }
            return c;
        }
        float4 flower(float2 p,float t,float power){
            float4 c=0.;
            for(int j=0;j<4;j++){
                float l=float(j);
                float pitch=37.+l*13.;
                float2 uv=float2(p.x-t*(17.+l*5.)-sin(t*1.5+p.y*.029)*9.,p.y-t*(14.+l*5.))/pitch+l*45.;
                float2 ix=floor(uv);
                float n=h2(ix),spin=t*(1.+n)+n*43.;
                float2 q=(fract(uv)-.25-.5*float2(h2(ix+1.4),n))*pitch;
                q+=float2(sin(spin)*3.,cos(spin*1.2)*3.);
                q=rot(q/(2.5+1.25*l),spin*.7);
                q.x/=.23+.72*abs(sin(spin));
                q.y-=.2*q.x*q.x;
                float d=length(q*float2(1.45,1.))-.93+max(0.,.24-abs(q.x)*1.5)*smoothstep(.54,.9,-q.y);
                float fold=.15*sin(q.x*3.2+spin)+.06*cos(12.*q.x+q.y);
                float3 pink=mix(float3(.85,.22,.44),float3(1.,.94,.95),sat(.58-q.y*.34+fold));
                float alpha=(1.-smoothstep(-.08,.1+.22*step(l,.5),d))*(.53+l*.15)*sat(n+power*.8);
                c=over(c,col(pink,alpha));
            }
            return c*smoothstep(0.,18.,p.y)*(1.-smoothstep(105.,127.,p.y));
        }
        float4 glow(float2 p,float t,float power,bool sun){
            float4 c=0.;
            if(sun){
                float x=p.x*.025+p.y*.038;
                float shaft=pow(noise(float2(x*.75,t*.22)),3.)+.26*noise(float2(x*4.6,t*.24));
                float a=exp(-sq((p.x-389.+p.y)*.0045))*shaft*.69;
                c=col(float3(1.,.78,.4),a*power*smoothstep(.0,35.,p.y)*(1.-smoothstep(100.,157.,p.y)));
            }
            for(int l=0;l<3;l++){
                float layer=float(l);
                float pitch=(sun ? 26.: 49.)+18.*layer;
                float2 grid=p/pitch+float2(.43,.12)*layer;
                float n=h2(floor(grid)+layer*24.5);
                float phase=t*(.55+n)+n*30.;
                float2 delta=(fract(grid)-.5)*pitch;
                delta+=pitch*(.255*float2(sin(phase),cos(phase*.67))+.05*float2(sin(3.5*phase),cos(phase*4.)));
                float r=length(delta);
                float pulse=.055+.945*pow(.5+.5*cos(phase*2.65),3.);
                float core=exp(-sq(r/(.46+layer*.38)));
                float halo=exp(-sq(r/(2.8+3.6*layer)));
                float3 tint=sun?float3(1.,.84,.51):mix(float3(.62,1.,.17),float3(1.,.81,.16),n);
                float alpha=smoothstep(.0,20.,p.y)*(1.-smoothstep(98.,132.,p.y))*sat(power*1.35);
                c=over(c,col(tint,halo*(sun?.14:.44)*pulse*alpha));
                c=over(c,col(tint+core*.56,core*alpha*(.32+pulse)));
            }
            return c;
        }
        fragment float4 atmosphereMain(V in [[stage_in]],constant float4& u [[buffer(0)]],constant float4& canvas [[buffer(1)]]){
            float2 p=in.uv*canvas.xy;
            float fade=smoothstep(0.,canvas.z+11.,min(p.x,canvas.x-p.x));
            p.x+=295.-canvas.x*.5;
            Box box={canvas.x*.5-canvas.z,canvas.y-canvas.w,u.w};
            float t=u.x,power=u.z;
            int kind=int(u.y);
            if(kind==0 || p.y>box.bottom+11. || (kind!=2 && p.y>160.))return 0.;
            float4 c=0.;
            if(kind==1)c=snow(p,t,power,box);
            else if(kind==2)c=rain(p,t,power,box);
            else if(kind==3)c=flower(p,t,power);
            else c=glow(p,t,power,kind==5);
            // 유리와 글씨는 무채색으로 유지하고 빛에만 약한 고유색을 남깁니다.
            float gray=dot(c.rgb,float3(.2126,.7152,.0722));
            c.rgb=mix(float3(gray),c.rgb,kind<3 ? .12 : .32);
            return c*fade*sat(.27+power*1.2);
        }
        """#
}

final class AtmosphereGPU {
    static let shared: AtmosphereGPU? = {
        do { return try AtmosphereGPU() } catch {
            NSLog("날씨 셰이더 오류 %@", String(describing: error))
            return nil
        }
    }()
    let device: MTLDevice
    let queue: MTLCommandQueue
    let pipeline: MTLRenderPipelineState
    init() throws {
        guard let gpu = MTLCreateSystemDefaultDevice(), let q = gpu.makeCommandQueue() else {
            throw CocoaError(.featureUnsupported)
        }
        device = gpu
        queue = q
        let lib = try gpu.makeLibrary(source: WeatherSource.metal, options: nil)
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = lib.makeFunction(name: "vertexMain")
        descriptor.fragmentFunction = lib.makeFunction(name: "atmosphereMain")
        descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
        pipeline = try gpu.makeRenderPipelineState(descriptor: descriptor)
    }
    func encode(
        _ descriptor: MTLRenderPassDescriptor, time: Double, kind: Season, power: Double,
        size: CGSize, layout: WeatherLayout
    ) -> MTLCommandBuffer? {
        guard let b = queue.makeCommandBuffer(), let encoder = b.makeRenderCommandEncoder(descriptor: descriptor) else {
            return nil
        }
        var u = SIMD4<Float>(Float(time), Float(kind.rawValue), Float(power), Float(layout.radius))
        var canvas = SIMD4<Float>(Float(size.width), Float(size.height), Float(layout.side), Float(layout.bottom))
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(&u, length: MemoryLayout<SIMD4<Float>>.stride, index: 0)
        encoder.setFragmentBytes(&canvas, length: MemoryLayout<SIMD4<Float>>.stride, index: 1)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        return b
    }
}
final class SkyView: MTKView {
    var kind: Season = .clear
    var amount = 0.8
    var frozen = false
    var shown = false
    var weatherLayout = WeatherLayout.quick
    private static let origin = CACurrentMediaTime()
    private var listeners = [NSObjectProtocol]()
    private var clock: Timer?
    override init(frame: CGRect, device: MTLDevice?) {
        super.init(frame: frame, device: device)
        clearColor = MTLClearColorMake(0, 0, 0, 0)
        colorPixelFormat = .bgra8Unorm
        layer?.isOpaque = false
        layer?.backgroundColor = NSColor.clear.cgColor
        // MTKView의 자동 재생과 겹치지 않게 한 개의 시계만 사용합니다.
        isPaused = true
        enableSetNeedsDisplay = false
    }
    required init(coder: NSCoder) { fatalError() }
    override var isOpaque: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        listeners.forEach { NotificationCenter.default.removeObserver($0) }
        listeners = []
        if let window {
            for name in [
                NSWindow.didChangeOcclusionStateNotification, NSWindow.didBecomeKeyNotification,
                NSWindow.didDeminiaturizeNotification, NSWindow.didChangeScreenNotification,
            ] {
                listeners.append(
                    NotificationCenter.default.addObserver(
                        forName: name, object: window, queue: .main
                    ) { [weak self] _ in self?.sync() })
            }
            listeners.append(
                NotificationCenter.default.addObserver(
                    forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main
                ) { [weak self] _ in self?.sync() })
        }
        sync()
    }
    override func viewDidHide() {
        super.viewDidHide()
        stopClock()
    }
    override func viewDidUnhide() {
        super.viewDidUnhide()
        sync()
    }
    deinit {
        clock?.invalidate()
        listeners.forEach { NotificationCenter.default.removeObserver($0) }
    }
    private var present: Bool {
        shown && kind != .clear && !isHiddenOrHasHiddenAncestor && window?.occlusionState.contains(.visible) == true
    }
    func stopClock() {
        clock?.invalidate()
        clock = nil
    }
    func sync() {
        guard present, !frozen else {
            stopClock()
            if present { draw() }
            return
        }
        let interval = 1.0 / (ProcessInfo.processInfo.isLowPowerModeEnabled ? 20.0 : 40.0)
        if let clock, clock.isValid && clock.timeInterval == interval { return }
        stopClock()
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.draw() }
        }
        clock = timer
        RunLoop.main.add(timer, forMode: .common)
        RunLoop.main.add(timer, forMode: .modalPanel)
    }
    override func draw(_ dirtyRect: NSRect) {
        guard present, bounds.width > 0, bounds.height > 0 else { return }
        guard let gpu = AtmosphereGPU.shared, let desc = currentRenderPassDescriptor, let target = currentDrawable
        else { return }
        let intensity = ProcessInfo.processInfo.isLowPowerModeEnabled ? 0.56 * amount : amount
        let command = gpu.encode(
            desc, time: frozen ? 4.9 : CACurrentMediaTime() - Self.origin + 2.1, kind: kind, power: intensity,
            size: bounds.size, layout: weatherLayout)
        command?.present(target)
        command?.commit()
    }
}
struct Atmosphere: NSViewRepresentable {
    let kind: Season
    let power: Double
    let visible: Bool
    var layout: WeatherLayout = .quick
    @Environment(\.accessibilityReduceMotion) private var reduce
    func makeNSView(context: Context) -> SkyView { SkyView(frame: .zero, device: AtmosphereGPU.shared?.device) }
    func updateNSView(_ v: SkyView, context: Context) {
        v.kind = kind
        v.weatherLayout = layout
        v.amount = power
        v.shown = visible
        v.frozen = reduce
        v.sync()
    }
    static func dismantleNSView(_ v: SkyView, coordinator: ()) {
        v.shown = false
        v.stopClock()
    }
}

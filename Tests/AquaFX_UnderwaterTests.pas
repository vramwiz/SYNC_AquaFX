unit AquaFX_UnderwaterTests;

// 本番AUF2の「下から」スタイルについて、設定の反映、画像の位置・透明度、描画の再現性を検査する。

{$R+}
{$Q+}

interface

uses
  AviUtl2FilterTypes, AquaFX_Renderer;

type
  TAquaCheckFrame = reference to function(const Input: TAquaPixels; Width, Height: Integer;
    Time: Double; FilterObject: Boolean): TAquaPixels;

// Tableは読み込み済みの本番AUF2のテーブル。Frameは検査用の入力を渡し、出力RGBAを複製して返す。
// テーブルの標準項目を検査中に更新し、確認画像をImageDirectoryへ保存する。
procedure VerifyNativeUnderwater(Table: PFILTER_PLUGIN_TABLE; const Frame: TAquaCheckFrame;
  const ImageDirectory: string);

implementation

uses
  System.SysUtils, System.Math, System.Diagnostics, AquaFX_Settings, AquaFX_RenderTestSupport;

var
  SavedStyleValue: string;

function AcceptUnderwaterItem(Obj: OBJECT_HANDLE; Effect, Item: PWideChar;
  Value: PAnsiChar): Boolean; cdecl;
begin
  Result := (Obj = Pointer(1234)) and (string(Effect) = '水面演出:2') and
    (Item <> nil) and (Value <> nil);
  if Result and (string(Item) = '表示スタイル') then
    SavedStyleValue := UTF8ToString(UTF8String(Value));
end;

function PreviewInput(Width, Height: Integer): TAquaPixels;
var
  X, Y: Integer;
  U, V, Clouds: Double;
  Pixel: TPIXEL_RGBA;
begin
  SetLength(Result, Width * Height);
  // 規則的な輪郭と緩やかな階調を含む、空に人物を置いた合成の検査素材。
  for Y := 0 to Height - 1 do
    for X := 0 to Width - 1 do
    begin
      U := (X + 0.5) / Width;
      V := (Y + 0.5) / Height;
      Clouds := Sqr(Max(0.0, 1 - Sqr((U - 0.16) / 0.29) - Sqr((V - 0.38) / 0.15))) +
        Sqr(Max(0.0, 1 - Sqr((U - 0.91) / 0.35) - Sqr((V - 0.29) / 0.18)));
      Pixel.R := Round(65 + 72 * V + 90 * Clouds);
      Pixel.G := Round(136 + 44 * V + 63 * Clouds);
      Pixel.B := Round(192 + 34 * V + 27 * Clouds);
      if Sqr((U - 0.56) / 0.22) + Sqr((V - 1.02) / 0.47) < 1 then
      begin
        Pixel.R := 39; Pixel.G := 46; Pixel.B := 59;
        if Abs(U - 0.56) < 0.065 * (1.2 - V) then
        begin
          Pixel.R := 169; Pixel.G := 100; Pixel.B := 64;
        end;
      end;
      if Sqr((U - 0.56) / 0.093) + Sqr((V - 0.49) / 0.20) < 1 then
      begin
        Pixel.R := 194; Pixel.G := 143; Pixel.B := 111;
        if (V < 0.36 + U * 0.12) or (V < 0.59 - U * 0.15) and (U < 0.489) then
        begin
          Pixel.R := 46; Pixel.G := 36; Pixel.B := 42;
        end;
      end;
      if (Sqr((Abs(U - 0.56) - 0.033) / 0.012) + Sqr((V - 0.49) / 0.011) < 1) or
        (Sqr((U - 0.565) / 0.029) + Sqr((V - 0.59) / 0.006) < 1) then
      begin
        Pixel.R := 75; Pixel.G := 51; Pixel.B := 57;
      end;
      Pixel.A := 255;
      Result[Y * Width + X] := Pixel;
    end;
end;

procedure VerifyNativeUnderwater(Table: PFILTER_PLUGIN_TABLE; const Frame: TAquaCheckFrame;
  const ImageDirectory: string);
const
  W = 640;
  H = 360;
  AtTime = 1.35;
type
  PSelectChoice = ^TFILTER_ITEM_SELECT_ITEM;
var
  Edit: TEDIT_SECTION;
  Style, Preset, DisplayMode, Shape: PFILTER_ITEM_SELECT;
  Choice: PSelectChoice;
  Rain, Bubbles: PFILTER_ITEM_CHECK;
  Color: PFILTER_ITEM_COLOR;
  Input, Base, Effect, Overlay, Mask, Comparison: TAquaPixels;
  Before, Settings: TAquaSettings;
  Track: TAquaTrack;
  Changed, I, Y: Integer;
  Timer: TStopwatch;
  FullHD: TAquaPixels;
  Times: array[0..4] of Double;
  SwapTime: Double;

  procedure SetTrack(Entry: TAquaTrack; Value: Double);
  begin
    PFILTER_ITEM_TRACK(FindItem(Table, AQUA_TRACK_DEFINITIONS[Entry].Name, 'track'))^.Value := Value;
  end;

  procedure Apply(PresetID: TAquaPreset);
  begin
    Preset^.Value := Ord(PresetID);
    PFILTER_ITEM_BUTTON(FindItem(Table, '設定', 'button'))^.Callback2(
      @Edit, Pointer(1234), '水面演出:2', '設定');
  end;

  procedure CheckTrackEffects(First, Last: TAquaTrack; const Reference: TAquaPixels);
  var
    Entry: TAquaTrack;
    Definition: TAquaTrackDefinition;
  begin
    for Entry := First to Last do
    begin
      Definition := AQUA_TRACK_DEFINITIONS[Entry];
      SetTrack(Entry, Definition.MaxValue);
      if Settings.Tracks[Entry] = Definition.MaxValue then SetTrack(Entry, Definition.MinValue);
      Check(not Same(Reference, Frame(Input, W, H, AtTime, False)),
        'Underwater track had no effect: ' + string(Definition.Name));
      SetTrack(Entry, Settings.Tracks[Entry]);
    end;
  end;

begin
  Style := FindItem(Table, '表示スタイル', 'select');
  Choice := PSelectChoice(Style^.List);
  Check((string(Choice^.Name) = '通常') and (Choice^.Value = Ord(astNormal)), 'Normal style option');
  Inc(Choice);
  Check((string(Choice^.Name) = '下から') and (Choice^.Value = Ord(astUnderwater)), 'Underwater style option');
  Inc(Choice);
  Check(Choice^.Name = nil, 'Underwater style list termination');
  Preset := FindItem(Table, 'プリセット', 'select');
  Choice := PSelectChoice(Preset^.List);
  Inc(Choice, Ord(apUnderwater));
  Check((string(Choice^.Name) = '水中から見上げる') and (Choice^.Value = Ord(apUnderwater)),
    'Underwater preset position');
  Inc(Choice);
  Check(Choice^.Name = nil, 'Underwater preset list termination');
  Rain := FindItem(Table, '雨の有無', 'check');
  Bubbles := FindItem(Table, '気泡の有無', 'check');
  Color := FindItem(Table, '水に加算する色', 'color');
  DisplayMode := FindItem(Table, '表示モード', 'select');
  Shape := FindItem(Table, '水面形状', 'select');
  Settings := AquaPresetSettings(apUnderwater);
  Edit := Default(TEDIT_SECTION);
  Edit.SetObjectItemValue := AcceptUnderwaterItem;
  SetTrack(atTransparency, 0);
  SetTrack(atSeed, 1);
  DisplayMode^.Value := Ord(adImage);
  Apply(apUnderwater);
  Check((Style^.Value = Ord(astUnderwater)) and (SavedStyleValue = '下から'), 'Underwater style preset');
  Check((DisplayMode^.Value = Ord(adImage)) and (Rain^.Value = 0) and (Bubbles^.Value = 1),
    'Underwater preset defaults');
  for Track := atUnderwaterTransparency to atUnderwaterBubbleRandom do
    Check(PFILTER_ITEM_TRACK(FindItem(Table, AQUA_TRACK_DEFINITIONS[Track].Name, 'track'))^.Value =
      Settings.Tracks[Track], 'Underwater preset track: ' + string(AQUA_TRACK_DEFINITIONS[Track].Name));
  Check((Cardinal(Color^.R) shl 16 or Cardinal(Color^.G) shl 8 or Cardinal(Color^.B)) =
    Settings.UnderwaterColorRGB, 'Underwater preset tint');
  Input := PreviewInput(W, H);
  Effect := Frame(Input, W, H, AtTime, False);
  Check(not Same(Input, Effect), 'Underwater preset left the input unmodified');
  Check(not Same(Effect, Frame(Input, W, H, 2.65, False)), 'Underwater preset does not animate');
  Check(Same(Effect, Frame(Input, W, H, AtTime, False)), 'Underwater reverse seek');
  Check(Same(Effect, Frame(Input, W, H, AtTime, True)), 'Filter object with input differed');

  // 水面形状や投影が人物・空の全体位置を変えないことを通常の候補値で確認する。
  DisplayMode^.Value := Ord(adEffectsOnly);
  Shape^.Value := Ord(asRain);
  SetTrack(atTilt, 70);
  SetTrack(atX, 120);
  SetTrack(atZoom, 27);
  Check(Same(Effect, Frame(Input, W, H, AtTime, False)), 'Underwater applied global geometry');
  SetTrack(atX, 0);
  SetTrack(atZoom, 100);
  Apply(apUnderwater);
  SetTrack(atTransparency, 100);
  Check(Same(Input, Frame(Input, W, H, AtTime, False)), 'Effect transparency changed the input');
  SetTrack(atTransparency, 0);
  CheckTrackEffects(atUnderwaterTransparency, atRefractionRange, Effect);
  CheckTrackEffects(atUnderwaterBubbles, atUnderwaterBubbleRandom, Effect);
  Color^.R := 255; Color^.G := 0; Color^.B := 0;
  Check(not Same(Effect, Frame(Input, W, H, AtTime, False)), 'Underwater additive color');
  Apply(apUnderwater);

  Rain^.Value := 1;
  Base := Frame(Input, W, H, AtTime, False);
  Check(not Same(Effect, Base), 'Rain did not affect the surface');
  CheckTrackEffects(atImpactRate, atImpactRandom, Base);
  Check(not Same(Base, Frame(Input, W, H, AtTime + 0.40, False)), 'Rain phase did not advance');
  Check(Same(Base, Frame(Input, W, H, AtTime, False)), 'Rain reverse seek');
  SetTrack(atImpactRate, 100);
  Check(Length(Frame(Input, W, H, -1.0E9, False)) = W * H, 'Rain at a long negative time');
  SetTrack(atImpactRate, Settings.Tracks[atImpactRate]);
  SaveRenderTestPNG(Base, W, H, ImageDirectory + 'underwater_rain.png');
  Changed := 0;
  for I := 0 to High(Base) do
    if PCardinal(@Base[I])^ <> PCardinal(@Effect[I])^ then Inc(Changed);
  Check((Changed > 0) and (Changed < W * H div 3), 'Rain should only affect local rings');
  SetTrack(atImpactRate, 0);
  Check(Same(Effect, Frame(Input, W, H, AtTime, False)), 'Rain frequency zero did not disable drops');

  Apply(apUnderwater);
  Bubbles^.Value := 0;
  Check(not Same(Effect, Frame(Input, W, H, AtTime, False)), 'Underwater bubble toggle');
  Apply(apUnderwater);
  Mask := Copy(Input);
  for I := 0 to High(Mask) do
    if I mod W < 100 then Mask[I].A := Byte((I mod W) div 12 * 24);
  Base := Frame(Mask, W, H, AtTime, False);
  for I := 0 to High(Mask) do
  begin
    Check(Base[I].A = Mask[I].A, 'Underwater changed input alpha');
    if Mask[I].A = 0 then
      Check(PCardinal(@Base[I])^ = PCardinal(@Mask[I])^, 'Underwater painted outside input');
  end;
  Overlay := Frame(nil, W, H, AtTime, True);
  Check((Overlay[W * H div 2].A > 0) and (Overlay[W * H div 2].A < 255),
    'Underwater overlay without a source should be translucent');
  SetLength(Mask, W * H);
  FillChar(Mask[0], Length(Mask) * SizeOf(TPIXEL_RGBA), 0);
  Check(Same(Overlay, Frame(Mask, W, H, AtTime, True)), 'Transparent filter input did not produce overlay');
  Check(Same(Mask, Frame(Mask, W, H, AtTime, False)), 'Underwater painted a transparent object');
  Check(Length(Frame(Copy(Input, 0, 7), 1, 7, -0.75, False)) = 7, 'Underwater one-pixel width');
  Check(Length(Frame(Copy(Input, 0, 7), 7, 1, -0.75, False)) = 7, 'Underwater one-pixel height');

  // 中立の水と静止した面で入力が完全一致することを確認する。
  SetTrack(atUnderwaterTransparency, 100);
  SetTrack(atUnderwaterBrightness, 0);
  SetTrack(atUnderwaterTint, 0);
  SetTrack(atUnderwaterTurbidity, 0);
  SetTrack(atSwayStrength, 0);
  SetTrack(atSwayRise, 0);
  SetTrack(atUnderwaterWaveCount, 0);
  Bubbles^.Value := 0;
  Check(Same(Input, Frame(Input, W, H, AtTime, False)), 'A neutral surface changed the input');

  Before := AquaPresetSettings(apSea);
  Apply(apSea);
  Check((Style^.Value = Ord(Before.Style)) and (SavedStyleValue = '通常'), 'Ordinary preset did not reset style');
  Style^.Value := Ord(astUnderwater);
  Bubbles^.Value := 1;
  Check(Same(Effect, Frame(Input, W, H, AtTime, False)), 'Style relied on the selected preset');

  SetLength(Comparison, W * 2 * H);
  for Y := 0 to H - 1 do
  begin
    Move(Input[Y * W], Comparison[Y * W * 2], W * SizeOf(TPIXEL_RGBA));
    Move(Effect[Y * W], Comparison[Y * W * 2 + W], W * SizeOf(TPIXEL_RGBA));
  end;
  SaveRenderTestPNG(Comparison, W * 2, H, ImageDirectory + 'underwater_comparison.png');

  FullHD := PreviewInput(1920, 1080);
  Rain^.Value := 1;
  Base := Frame(FullHD, 1920, 1080, AtTime, False);
  for I := 0 to High(Times) do
  begin
    Timer := TStopwatch.StartNew;
    Base := Frame(FullHD, 1920, 1080, AtTime + I * 0.1, False);
    Times[I] := Timer.Elapsed.TotalMilliseconds;
  end;
  for I := 1 to High(Times) do
    for Y := I downto 1 do
      if Times[Y] < Times[Y - 1] then
      begin
        SwapTime := Times[Y];
        Times[Y] := Times[Y - 1];
        Times[Y - 1] := SwapTime;
      end;
  Writeln('Underwater Full HD with rain, median milliseconds (including test copy): ', Times[2]:0:2);
  Writeln('PASS underwater: style, saved settings, all controls, local rain, bubbles, alpha and reverse seek');
end;

end.

unit AquaFX_Parameters;

// Copyright (c) 2026 VRAMの魔術師
// SPDX-License-Identifier: GPL-3.0-only

// 最上段のプリセットと設定ボタンから、下の標準パラメータへ一括反映する。
// SYNC_ParticleFX と同じ編集APIを使い、個別調整可能な値として保存する。

interface

uses
  AquaFX_Settings;

// SetupPluginTableの直後に呼び、DLL所有の標準項目を保存互換の順序でテーブルへ登録する。
// 項目のアドレスはDLLの寿命中有効。ホストが使用中のテーブルには登録し直さない。
procedure RegisterAquaFXParameters;
// ホストが設定した現在値を範囲内の設定へ複製する。ホスト項目や保存値は変更しない。
function ReadAquaFXSettings: TAquaSettings;

implementation

uses
  System.Math, System.SysUtils, Winapi.Windows,
  AviUtl2FilterTypes, PluginFilterTable;

type
  TAquaSelect = (slPreset, slDisplayMode, slShape, slStyle);

var
  Selects: array[TAquaSelect] of TFILTER_ITEM_SELECT;
  Options: array[TAquaSelect, 0..AQUA_PRESET_COUNT] of TFILTER_ITEM_SELECT_ITEM;
  Tracks: array[TAquaTrack] of TFILTER_ITEM_TRACK;
  Checks: array[TAquaComponent] of TFILTER_ITEM_CHECK;
  LiquidColor, OilColor, UnderwaterColor: TFILTER_ITEM_COLOR;
  UnderwaterRain, UnderwaterBubbles: TFILTER_ITEM_CHECK;
  SettingsButton: TFILTER_ITEM_BUTTON;
  SurfaceGroup, SurfaceGroupEnd: TFILTER_ITEM_GROUP;
  WaveGroup, WaveGroupEnd: TFILTER_ITEM_GROUP;
  PlacementGroup, PlacementGroupEnd: TFILTER_ITEM_GROUP;
  OilGroup, OilGroupEnd: TFILTER_ITEM_GROUP;
  VortexGroup, VortexGroupEnd: TFILTER_ITEM_GROUP;
  ShoreGroup, ShoreGroupEnd: TFILTER_ITEM_GROUP;
  DrainGroup, DrainGroupEnd: TFILTER_ITEM_GROUP;
  FlushGroup, FlushGroupEnd: TFILTER_ITEM_GROUP;
  WeatherGroup, WeatherGroupEnd: TFILTER_ITEM_GROUP;
  WaterDepthGroup, WaterDepthGroupEnd: TFILTER_ITEM_GROUP;
  UnderwaterLookGroup, UnderwaterLookGroupEnd: TFILTER_ITEM_GROUP;
  UnderwaterSwayGroup, UnderwaterSwayGroupEnd: TFILTER_ITEM_GROUP;
  UnderwaterWaveGroup, UnderwaterWaveGroupEnd: TFILTER_ITEM_GROUP;
  RefractionGroup, RefractionGroupEnd: TFILTER_ITEM_GROUP;
  ImpactGroup, ImpactGroupEnd: TFILTER_ITEM_GROUP;
  UnderwaterBubbleGroup, UnderwaterBubbleGroupEnd: TFILTER_ITEM_GROUP;

// EditとObjをボタン呼出中に借用し、Effectで指定したエフェクトの標準項目を保存値として更新する。
// 表示モード・配置・シードは利用者の調整を保つ。失敗はデバッグ出力へ記録する。
procedure ApplyPreset(Edit: PEDIT_SECTION; Obj: OBJECT_HANDLE;
  Effect, Item: PWideChar); cdecl;
var
  Preset: TAquaSettings;
  Track: TAquaTrack;
  Component: TAquaComponent;
  TargetEffect: string;
  Text: UTF8String;

  procedure SetItem(Name: PWideChar; const Value: UTF8String);
  begin
    if not Edit^.SetObjectItemValue(Obj, PWideChar(TargetEffect), Name,
      PAnsiChar(Value)) then
      raise EInvalidOp.CreateFmt('Preset item could not be set: %s', [string(Name)]);
  end;

  procedure SetColor(var Color: TFILTER_ITEM_COLOR; RGB: Cardinal);
  begin
    SetItem(Color.Name, UTF8String(IntToHex(RGB, 6)));
    Color.R := Byte((RGB shr 16) and $FF);
    Color.G := Byte((RGB shr 8) and $FF);
    Color.B := Byte(RGB and $FF);
  end;

  procedure SetCheck(var Check: TFILTER_ITEM_CHECK; Enabled: Boolean);
  begin
    SetItem(Check.Name, UTF8String(IntToStr(Ord(Enabled))));
    Check.Value := Ord(Enabled);
  end;

begin
  if (Edit = nil) or (Obj = nil) or (Effect = nil) then Exit;
  if not Assigned(Edit^.SetObjectItemValue) then Exit;
  try
    // SDKから渡された対象名を使い、同じフィルターの2個目以降も区別する。
    TargetEffect := Effect;
    Preset := AquaPresetSettings(TAquaPreset(EnsureRange(
      Selects[slPreset].Value, Ord(Low(TAquaPreset)), Ord(High(TAquaPreset)))));

    // 選択項目の編集APIは数値IDではなく、保存形式と同じ選択肢名を受け取る。
    SetItem(Selects[slShape].Name, UTF8String(AQUA_SHAPE_NAMES[Preset.Shape]));
    Selects[slShape].Value := Ord(Preset.Shape);
    SetColor(LiquidColor, Preset.ColorRGB);
    SetColor(OilColor, Preset.OilColorRGB);

    for Component := Low(TAquaComponent) to High(TAquaComponent) do
      SetCheck(Checks[Component], Component in Preset.Components);

    for Track := Low(TAquaTrack) to High(TAquaTrack) do
    begin
      // 乱数の再現条件、表示モード、利用者の配置はプリセットで変更しない。
      if (Track = atSeed) or (Track in AQUA_PLACEMENT_TRACKS) or
        (Track in AQUA_VORTEX_PLACEMENT_TRACKS) then Continue;
      Text := UTF8String(FloatToStr(Preset.Tracks[Track], TFormatSettings.Invariant));
      SetItem(Tracks[Track].Name, Text);
      Tracks[Track].Value := Preset.Tracks[Track];
    end;
    SetColor(UnderwaterColor, Preset.UnderwaterColorRGB);
    SetCheck(UnderwaterRain, Preset.UnderwaterRain);
    SetCheck(UnderwaterBubbles, Preset.UnderwaterBubbles);
    SetItem(Selects[slStyle].Name, UTF8String(AQUA_STYLE_NAMES[Preset.Style]));
    Selects[slStyle].Value := Ord(Preset.Style);
  except
    on E: Exception do
      OutputDebugString(PWideChar('SYNC_AquaFX settings: ' + E.Message));
  end;
end;

procedure RegisterSelect(Item: TAquaSelect; Name: PWideChar;
  const Names: array of PWideChar; InitialValue: Integer);
var
  I: Integer;
begin
  if Length(Names) >= Length(Options[Item]) then
    raise ERangeError.Create('Selection options exceed the reserved terminator');
  FillChar(Options[Item], SizeOf(Options[Item]), 0);
  for I := 0 to High(Names) do
  begin
    Options[Item, I].Name := Names[I];
    Options[Item, I].Value := I;
  end;
  AddSelect(Selects[Item], Name, InitialValue, @Options[Item, 0]);
end;

procedure RegisterAquaFXParameters;
var
  Settings: TAquaSettings;
  Track: TAquaTrack;

  procedure AddTrackRange(First, Last: TAquaTrack);
  var
    Entry: TAquaTrack;
  begin
    for Entry := First to Last do
      AddTrack(Tracks[Entry], AQUA_TRACK_DEFINITIONS[Entry].Name,
        Settings.Tracks[Entry], AQUA_TRACK_DEFINITIONS[Entry].MinValue,
        AQUA_TRACK_DEFINITIONS[Entry].MaxValue, AQUA_TRACK_DEFINITIONS[Entry].Step);
  end;

begin
  Settings := AquaPresetSettings(apSea);

  // 折りたたみグループの外で、常に最上段へ登録する。
  RegisterSelect(slPreset, 'プリセット', AQUA_PRESET_NAMES, Ord(apSea));
  AddButton(SettingsButton, '設定', ApplyPreset);

  RegisterSelect(slDisplayMode, '表示モード', AQUA_DISPLAY_NAMES, Ord(adBackground));
  AddGroup(SurfaceGroup, '水面', 1);
  AddCheck(Checks[acSurface], AQUA_COMPONENT_NAMES[acSurface], 1);
  RegisterSelect(slShape, '水面形状', AQUA_SHAPE_NAMES, Ord(Settings.Shape));
  AddColor(LiquidColor, '液体色', Byte(Settings.ColorRGB and $FF),
    Byte((Settings.ColorRGB shr 8) and $FF),
    Byte((Settings.ColorRGB shr 16) and $FF));

  AddGroup(SurfaceGroupEnd, '', 1);
  AddGroup(PlacementGroup, '座標・変形', 1);
  for Track := atX to atTransparency do
    AddTrack(Tracks[Track], AQUA_TRACK_DEFINITIONS[Track].Name,
      Settings.Tracks[Track], AQUA_TRACK_DEFINITIONS[Track].MinValue,
      AQUA_TRACK_DEFINITIONS[Track].MaxValue, AQUA_TRACK_DEFINITIONS[Track].Step);
  AddGroup(PlacementGroupEnd, '', 1);

  AddGroup(WaveGroup, '波', 1);
  AddCheck(Checks[acWaves], AQUA_COMPONENT_NAMES[acWaves], 1);
  for Track := Low(TAquaTrack) to atFoam do
    AddTrack(Tracks[Track], AQUA_TRACK_DEFINITIONS[Track].Name,
      Settings.Tracks[Track], AQUA_TRACK_DEFINITIONS[Track].MinValue,
      AQUA_TRACK_DEFINITIONS[Track].MaxValue,
      AQUA_TRACK_DEFINITIONS[Track].Step);
  AddGroup(WaveGroupEnd, '', 1);

  for Track := atTilt to atSeed do
    AddTrack(Tracks[Track], AQUA_TRACK_DEFINITIONS[Track].Name,
      Settings.Tracks[Track], AQUA_TRACK_DEFINITIONS[Track].MinValue,
      AQUA_TRACK_DEFINITIONS[Track].MaxValue,
      AQUA_TRACK_DEFINITIONS[Track].Step);

  AddTrack(Tracks[atImageShading], AQUA_TRACK_DEFINITIONS[atImageShading].Name,
    Settings.Tracks[atImageShading], 0, 100, 1);
  for Track := atRippleScatter to atRippleAspect do
    AddTrack(Tracks[Track], AQUA_TRACK_DEFINITIONS[Track].Name,
      Settings.Tracks[Track], AQUA_TRACK_DEFINITIONS[Track].MinValue,
      AQUA_TRACK_DEFINITIONS[Track].MaxValue, AQUA_TRACK_DEFINITIONS[Track].Step);

  AddGroup(VortexGroup, '渦', 1);
  for Track := atVortexStrength to atVortexRadius do
    AddTrack(Tracks[Track], AQUA_TRACK_DEFINITIONS[Track].Name,
      Settings.Tracks[Track], AQUA_TRACK_DEFINITIONS[Track].MinValue,
      AQUA_TRACK_DEFINITIONS[Track].MaxValue, AQUA_TRACK_DEFINITIONS[Track].Step);
  AddGroup(VortexGroupEnd, '', 1);

  AddGroup(OilGroup, '表面の油', 1);
  // 旧プロジェクトの油膜の量を反映するため、既定のチェックは有効にする。
  AddCheck(Checks[acOil], AQUA_COMPONENT_NAMES[acOil], 1);
  AddColor(OilColor, '油膜色', Byte(Settings.OilColorRGB and $FF),
    Byte((Settings.OilColorRGB shr 8) and $FF), Byte((Settings.OilColorRGB shr 16) and $FF));
  for Track := atOilAmount to atOilGloss do
    AddTrack(Tracks[Track], AQUA_TRACK_DEFINITIONS[Track].Name,
      Settings.Tracks[Track], AQUA_TRACK_DEFINITIONS[Track].MinValue,
      AQUA_TRACK_DEFINITIONS[Track].MaxValue, AQUA_TRACK_DEFINITIONS[Track].Step);
  AddGroup(OilGroupEnd, '', 1);
  AddGroup(ShoreGroup, '海岸の寄せ返し', 1);
  for Track := atShoreReach to atShoreFoamLife do
    AddTrack(Tracks[Track], AQUA_TRACK_DEFINITIONS[Track].Name,
      Settings.Tracks[Track], AQUA_TRACK_DEFINITIONS[Track].MinValue,
      AQUA_TRACK_DEFINITIONS[Track].MaxValue, AQUA_TRACK_DEFINITIONS[Track].Step);
  AddGroup(ShoreGroupEnd, '', 1);
  // 既存項目の登録順を維持し、新しい保存項目は末尾へ追加する。
  AddGroup(DrainGroup, '渦の凹み・排水', 1);
  for Track := atVortexCenterX to atDrainAmount do
    AddTrack(Tracks[Track], AQUA_TRACK_DEFINITIONS[Track].Name,
      Settings.Tracks[Track], AQUA_TRACK_DEFINITIONS[Track].MinValue,
      AQUA_TRACK_DEFINITIONS[Track].MaxValue, AQUA_TRACK_DEFINITIONS[Track].Step);
  AddGroup(DrainGroupEnd, '', 1);
  AddGroup(FlushGroup, '角丸・トイレの流水', 1);
  for Track := atCornerRoundness to atFlushStop do
    AddTrack(Tracks[Track], AQUA_TRACK_DEFINITIONS[Track].Name,
      Settings.Tracks[Track], AQUA_TRACK_DEFINITIONS[Track].MinValue,
      AQUA_TRACK_DEFINITIONS[Track].MaxValue, AQUA_TRACK_DEFINITIONS[Track].Step);
  AddGroup(FlushGroupEnd, '', 1);
  AddGroup(WeatherGroup, '雨・雪', 1);
  for Track := atWeatherAmount to atRainPuddles do
    AddTrack(Tracks[Track], AQUA_TRACK_DEFINITIONS[Track].Name,
      Settings.Tracks[Track], AQUA_TRACK_DEFINITIONS[Track].MinValue,
      AQUA_TRACK_DEFINITIONS[Track].MaxValue, AQUA_TRACK_DEFINITIONS[Track].Step);
  AddGroup(WeatherGroupEnd, '', 1);
  AddGroup(WaterDepthGroup, '水面の立体感', 1);
  for Track := atWaveRelief to atBubbles do
    AddTrack(Tracks[Track], AQUA_TRACK_DEFINITIONS[Track].Name,
      Settings.Tracks[Track], AQUA_TRACK_DEFINITIONS[Track].MinValue,
      AQUA_TRACK_DEFINITIONS[Track].MaxValue, AQUA_TRACK_DEFINITIONS[Track].Step);
  AddGroup(WaterDepthGroupEnd, '', 1);

  RegisterSelect(slStyle, '表示スタイル', AQUA_STYLE_NAMES, Ord(astNormal));
  AddGroup(UnderwaterLookGroup, '下から見る水の見た目', 0);
  AddColor(UnderwaterColor, '水に加算する色', Byte(Settings.UnderwaterColorRGB and $FF),
    Byte((Settings.UnderwaterColorRGB shr 8) and $FF), Byte((Settings.UnderwaterColorRGB shr 16) and $FF));
  AddTrackRange(atUnderwaterTransparency, atUnderwaterTint);
  AddGroup(UnderwaterLookGroupEnd, '', 1);
  AddGroup(UnderwaterSwayGroup, '下から見る揺れ', 0);
  AddTrackRange(atSwayStrength, atSwayRise);
  AddGroup(UnderwaterSwayGroupEnd, '', 1);
  AddGroup(UnderwaterWaveGroup, '下から見る波', 0);
  AddTrackRange(atUnderwaterWaveSize, atUnderwaterWaveRandom);
  AddGroup(UnderwaterWaveGroupEnd, '', 1);
  AddGroup(RefractionGroup, '下から見る屈折・歪み', 0);
  AddTrackRange(atRefractionStrength, atRefractionRange);
  AddGroup(RefractionGroupEnd, '', 1);
  AddGroup(ImpactGroup, '下から見る雨粒・波紋', 0);
  AddCheck(UnderwaterRain, '雨の有無', Ord(Settings.UnderwaterRain));
  AddTrackRange(atImpactRate, atImpactRandom);
  AddGroup(ImpactGroupEnd, '', 1);
  AddGroup(UnderwaterBubbleGroup, '下から見る気泡', 0);
  AddCheck(UnderwaterBubbles, '気泡の有無', Ord(Settings.UnderwaterBubbles));
  AddTrackRange(atUnderwaterBubbles, atUnderwaterBubbleRandom);
  AddGroup(UnderwaterBubbleGroupEnd, '', 1);
end;

function ReadAquaFXSettings: TAquaSettings;
var
  Track: TAquaTrack;
  Component: TAquaComponent;
  Value: Double;
begin
  Result := AquaPresetSettings(apSea);
  Result.DisplayMode := TAquaDisplayMode(EnsureRange(Selects[slDisplayMode].Value,
    Ord(adBackground), Ord(adEffectsOnly)));
  Result.Style := TAquaStyle(EnsureRange(Selects[slStyle].Value,
    Ord(Low(TAquaStyle)), Ord(High(TAquaStyle))));
  Result.Shape := TAquaShape(EnsureRange(Selects[slShape].Value,
    Ord(Low(TAquaShape)), Ord(High(TAquaShape))));
  Result.ColorRGB := (Cardinal(LiquidColor.R) shl 16) or
    (Cardinal(LiquidColor.G) shl 8) or Cardinal(LiquidColor.B);
  Result.OilColorRGB := (Cardinal(OilColor.R) shl 16) or
    (Cardinal(OilColor.G) shl 8) or Cardinal(OilColor.B);
  Result.UnderwaterColorRGB := (Cardinal(UnderwaterColor.R) shl 16) or
    (Cardinal(UnderwaterColor.G) shl 8) or Cardinal(UnderwaterColor.B);
  Result.UnderwaterRain := UnderwaterRain.Value <> 0;
  Result.UnderwaterBubbles := UnderwaterBubbles.Value <> 0;
  Result.Components := [];
  for Component := Low(TAquaComponent) to High(TAquaComponent) do
    if Checks[Component].Value <> 0 then Include(Result.Components, Component);
  for Track := Low(TAquaTrack) to High(TAquaTrack) do
  begin
    Value := Tracks[Track].Value;
    if IsNan(Value) or IsInfinite(Value) then Continue;
    Result.Tracks[Track] := EnsureRange(Value,
      AQUA_TRACK_DEFINITIONS[Track].MinValue, AQUA_TRACK_DEFINITIONS[Track].MaxValue);
  end;
end;

end.

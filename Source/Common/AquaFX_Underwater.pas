unit AquaFX_Underwater;

// Copyright (c) 2026 VRAMの魔術師
// SPDX-License-Identifier: GPL-3.0-only

// 水中側から見た水面の揺れ・光・雨の着水を低解像度の格子へ描き、手前の気泡を評価する。
// 位相・発生位置は時刻とシードから直接求める。再生順やホストのオブジェクトに依存しない。

interface

uses
  AquaFX_Settings;

type
  TAquaUnderwaterSample = record
    DX, DY, Light: Single;
  end;
  TAquaUnderwaterGrid = array of TAquaUnderwaterSample;
  TAquaUnderwaterMark = reference to procedure(X, Y: Integer; Coverage: Double);

// フレームの大きさはピクセル、Timeはオブジェクト内の秒。格子は画面の端から端までを等間隔に覆う。
// Gridは呼出側所有。長さをGridWidth*GridHeightに合わせて更新する。DX/DYの単位はピクセル。
procedure BuildAquaUnderwaterGrid(Width, Height, GridWidth, GridHeight: Integer;
  Time: Double; const Settings: TAquaSettings; var Grid: TAquaUnderwaterGrid);
// 画面内の気泡をラスタライズし、Blendへ画素座標と0～1の被覆率を同期的に渡す。
// Timeは秒、Opacityは効果全体の0～1の不透明度。Blendを呼出しの外へ保持しない。
procedure DrawAquaUnderwaterBubbles(Width, Height: Integer; Time, Opacity: Double;
  const Settings: TAquaSettings; const Blend: TAquaUnderwaterMark);

implementation

uses
  System.Math;

const
  Tau = 2 * Pi;

function UnitRange(Value: Double): Double; inline;
begin
  Result := EnsureRange(Value, 0.0, 1.0);
end;

function FloorIndex(Value: Double): Int64; inline;
begin
  Result := Trunc(Value);
  if Result > Value then Dec(Result);
end;

function Fraction(Value: Double): Double; inline;
begin
  Result := Value - FloorIndex(Value);
end;

function Pattern(Key: Int64; Channel: Integer; Seed: Double): Double;
begin
  Result := Fraction(Sin(Key * 12.9898 + Channel * 78.233 + Seed * 0.153) * 43758.5453);
end;

procedure AddSurfaceWave(var Grid: TAquaUnderwaterGrid; GridWidth, GridHeight: Integer;
  StepX, StepY, Direction, Frequency, Phase, Amplitude, Vertical, Light: Double);
var
  X, Y, Index: Integer;
  U, V, XSin, XCos, RowSin, RowCos, NextCos, PhaseY, DX, DY: Double;
begin
  if (Amplitude = 0) and (Vertical = 0) and (Light = 0) then Exit;
  SinCos(Direction, V, U);
  DX := U * Amplitude;
  DY := V * Amplitude + Vertical;
  SinCos(U * Frequency * StepX, XSin, XCos);
  PhaseY := V * Frequency * StepY;
  Index := 0;
  for Y := 0 to GridHeight - 1 do
  begin
    SinCos(Phase + Y * PhaseY, RowSin, RowCos);
    // 行の最初だけ三角関数を評価し、列は等間隔の位相差を加える。
    for X := 0 to GridWidth - 1 do
    begin
      Grid[Index].DX := Grid[Index].DX + DX * RowCos;
      Grid[Index].DY := Grid[Index].DY + DY * RowCos;
      Grid[Index].Light := Grid[Index].Light + Light * RowSin;
      NextCos := RowCos * XCos - RowSin * XSin;
      RowSin := RowSin * XCos + RowCos * XSin;
      RowCos := NextCos;
      Inc(Index);
    end;
  end;
end;

procedure AddRainRipples(var Grid: TAquaUnderwaterGrid; Width, Height, GridWidth,
  GridHeight: Integer; StepX, StepY, Time: Double; const Settings: TAquaSettings);
var
  Event, LastEvent: Int64;
  Seed, NowAtEvent, Age, Life, Rate, Variation, Drop, Size, Radius, RimWidth,
    MaxRadius, Strength, CenterX, CenterY, DX, DY, D2, Inner2, Outer2,
    Distance, Delta, Envelope, UnitSize: Double;
  X, Y, Left, Right, Top, Bottom, Index: Integer;
begin
  if not Settings.UnderwaterRain or (Settings.Tracks[atImpactRate] <= 0) then Exit;
  Seed := Settings.Tracks[atSeed];
  Rate := Max(1.0, Settings.Tracks[atImpactRate]) * 0.36;
  Life := Settings.Tracks[atImpactRippleLife];
  Variation := Settings.Tracks[atImpactRandom] * 0.01;
  UnitSize := Min(Width, Height);
  LastEvent := FloorIndex(Time * Rate);
  Event := FloorIndex((Time - Life) * Rate) - 1;
  while Event <= LastEvent do
  begin
    NowAtEvent := (Event + Pattern(Event, 12, Seed) * Variation * 0.88) / Rate;
    Age := Time - NowAtEvent;
    if (Age > 0) and (Age < Life) then
    begin
      Drop := (0.20 + Settings.Tracks[atImpactSize] * 0.008) *
        (1 - Variation * 0.7 * Pattern(Event, 13, Seed));
      Size := Settings.Tracks[atImpactRippleSize] * 0.01;
      MaxRadius := UnitSize * (0.035 + 0.21 * Size);
      Radius := UnitSize * (0.014 * Drop +
        Age * Settings.Tracks[atImpactRippleSpeed] * 0.01 * (0.12 + 0.17 * Size));
      if Radius < MaxRadius then
      begin
        // 等間隔の分布とシード付きの位置を混ぜ、ランダム性0でも着水点は画面に分散する。
        CenterX := (Width - 1) * ((1 - Variation) * Fraction(Event * 0.61803399) +
          Variation * Pattern(Event, 14, Seed));
        CenterY := (Height - 1) * ((1 - Variation) * Fraction(Event * 0.75487767) +
          Variation * Pattern(Event, 15, Seed));
        RimWidth := Max(Max(StepX, StepY), UnitSize * (0.006 + 0.009 * Drop));
        Strength := Drop * UnitRange(Age * 20) * Sqr(1 - Age / Life) *
          UnitRange((1 - Radius / MaxRadius) * 3.5);
        Inner2 := Sqr(Max(0.0, Radius - RimWidth));
        Outer2 := Sqr(Radius + RimWidth);
        Left := Max(0, Floor((CenterX - Radius - RimWidth) / StepX));
        Right := Min(GridWidth - 1, Ceil((CenterX + Radius + RimWidth) / StepX));
        Top := Max(0, Floor((CenterY - Radius - RimWidth) / StepY));
        Bottom := Min(GridHeight - 1, Ceil((CenterY + Radius + RimWidth) / StepY));
        for Y := Top to Bottom do
        begin
          DY := Y * StepY - CenterY;
          for X := Left to Right do
          begin
            DX := X * StepX - CenterX;
            D2 := Sqr(DX) + Sqr(DY);
            if (D2 <= Inner2) or (D2 >= Outer2) then Continue;
            Distance := Sqrt(D2);
            Delta := (Distance - Radius) / RimWidth;
            Envelope := Sqr(1 - Abs(Delta)) * Strength;
            Index := Y * GridWidth + X;
            Grid[Index].DX := Grid[Index].DX + (DX / Distance) * Delta * Envelope * 4.8;
            Grid[Index].DY := Grid[Index].DY + (DY / Distance) * Delta * Envelope * 4.8;
            Grid[Index].Light := Grid[Index].Light + Envelope * (0.50 + Delta);
          end;
        end;
      end;
    end;
    Inc(Event);
  end;
end;

procedure BuildAquaUnderwaterGrid(Width, Height, GridWidth, GridHeight: Integer;
  Time: Double; const Settings: TAquaSettings; var Grid: TAquaUnderwaterGrid);
var
  X, Y, I, Count, Index: Integer;
  Seed, StepX, StepY, UnitSize, U, V, Distance, Range, Weight, Scale,
    Direction, Sway, Rise, Frequency, Speed, WaveSize, Spread, Variation, Phase: Double;
begin
  SetLength(Grid, GridWidth * GridHeight);
  FillChar(Grid[0], Length(Grid) * SizeOf(TAquaUnderwaterSample), 0);
  Seed := Settings.Tracks[atSeed];
  StepX := Max(1.0, (Width - 1) / Max(1, GridWidth - 1));
  StepY := Max(1.0, (Height - 1) / Max(1, GridHeight - 1));
  UnitSize := Min(Width, Height);
  Direction := DegToRad(Settings.Tracks[atSwayDirection]);
  Sway := Settings.Tracks[atSwayStrength] * 0.01;
  Rise := Settings.Tracks[atSwayRise] * 0.01;
  Frequency := 3.2 + Settings.Tracks[atSwayDetail] * 0.14;
  Speed := Settings.Tracks[atSwaySpeed] * 0.01;
  Phase := Pattern(0, 1, Seed) * Tau - Time * Speed * 2.1;
  AddSurfaceWave(Grid, GridWidth, GridHeight, StepX / UnitSize, StepY / UnitSize,
    Direction, Frequency, Phase, Sway * 0.73, 0, Sway * 0.11);
  AddSurfaceWave(Grid, GridWidth, GridHeight, StepX / UnitSize, StepY / UnitSize,
    Direction + Pi * 0.61, Frequency * 0.58, Phase + 1.5, Sway * 0.33, Rise * 0.84,
    Rise * 0.19);

  Count := Round(Settings.Tracks[atUnderwaterWaveCount]);
  WaveSize := Settings.Tracks[atUnderwaterWaveSize] * 0.01;
  Speed := Settings.Tracks[atUnderwaterWaveSpeed] * 0.01;
  Spread := Settings.Tracks[atUnderwaterWaveSpread] * 0.01;
  Variation := Settings.Tracks[atUnderwaterWaveRandom] * 0.01;
  for I := 0 to Count - 1 do
  begin
    U := (I / Max(1, Count - 1) - 0.5) * 2 + (Pattern(I, 2, Seed) - 0.5) * Variation;
    Frequency := (8.0 + I * (2.8 + Spread * 1.5)) / (0.58 + WaveSize);
    Phase := I * 1.75 + Variation * Pattern(I, 3, Seed) * Tau - Time * Speed * Sqrt(Frequency);
    Weight := WaveSize * (1 - Pattern(I, 4, Seed) * Variation * 0.5) / (1 + I * 0.48);
    AddSurfaceWave(Grid, GridWidth, GridHeight, StepX / UnitSize, StepY / UnitSize,
      Direction + U * Spread * Pi, Frequency, Phase, Weight * 0.65, 0, Weight * 0.22);
  end;

  // 細かい屈折成分だけ時間倍率を分け、穏やかなうねりと別に速度を調整できる。
  Weight := UnitRange(Sway + Rise + WaveSize * Min(1, Count)) *
    Settings.Tracks[atRefractionDetail] * 0.01;
  Frequency := 13 + Settings.Tracks[atRefractionDetail] * 0.34;
  Speed := Settings.Tracks[atRefractionSpeed] * 0.01;
  AddSurfaceWave(Grid, GridWidth, GridHeight, StepX / UnitSize, StepY / UnitSize,
    Direction + 1.13, Frequency, Pattern(0, 5, Seed) * Tau + Time * Speed * 4.5,
    Weight * 0.42, 0, Weight * 0.12);

  AddRainRipples(Grid, Width, Height, GridWidth, GridHeight, StepX, StepY, Time, Settings);
  Range := Settings.Tracks[atRefractionRange] * 0.01;
  Scale := UnitSize * 0.00028 * Settings.Tracks[atRefractionStrength];
  if Range <= 0 then Scale := 0;
  Index := 0;
  for Y := 0 to GridHeight - 1 do
  begin
    V := 2 * Y / Max(1, GridHeight - 1) - 1;
    for X := 0 to GridWidth - 1 do
    begin
      Weight := Scale;
      if (Scale > 0) and (Range < 1) then
      begin
        U := 2 * X / Max(1, GridWidth - 1) - 1;
        Distance := Sqrt((Sqr(U) + Sqr(V)) * 0.5);
        Weight := Scale * Sqr(UnitRange(1 - (Distance - Range) / (Range * 0.25)));
      end;
      Grid[Index].DX := EnsureRange(Grid[Index].DX, -1.75, 1.75) * Weight;
      Grid[Index].DY := EnsureRange(Grid[Index].DY, -1.75, 1.75) * Weight;
      Inc(Index);
    end;
  end;
end;

procedure DrawAquaUnderwaterBubbles(Width, Height: Integer; Time, Opacity: Double;
  const Settings: TAquaSettings; const Blend: TAquaUnderwaterMark);
var
  I, X, Y, Left, Right, Top, Bottom, Count: Integer;
  Cycle: Int64;
  Seed, Variation, Period, Age, Phase, Size, Radius, CenterX, CenterY, Strength,
    U, V, D2, Rim, Glint: Double;
begin
  if not Settings.UnderwaterBubbles or (Settings.Tracks[atUnderwaterBubbles] <= 0) then Exit;
  Seed := Settings.Tracks[atSeed];
  Variation := Settings.Tracks[atUnderwaterBubbleRandom] * 0.01;
  Count := Ceil(Settings.Tracks[atUnderwaterBubbles] * 0.34);
  for I := 0 to Count - 1 do
  begin
    Period := 3.5 + (Pattern(I, 20, Seed) - 0.5) * 2.6 * Variation;
    Phase := Time * Settings.Tracks[atUnderwaterBubbleSpeed] * 0.01 / Period + I / Count;
    Cycle := FloorIndex(Phase);
    Age := Phase - Cycle;
    U := (1 - Variation) * (I + 0.5) / Count + Variation * Pattern(Cycle * 41 + I, 21, Seed);
    CenterX := Width * (0.5 + (U - 0.5) * (1 - Age * 0.22) +
      Sin(Age * Tau + I) * (0.009 + 0.020 * Variation));
    CenterY := Height * (1.05 - Age * (0.82 + Pattern(I, 22, Seed) * Variation * 0.36));
    Size := (0.004 + Settings.Tracks[atUnderwaterBubbleSize] * 0.00029) *
      (1 - Variation * Pattern(Cycle * 41 + I, 23, Seed) * 0.65);
    Radius := EnsureRange(Min(Width, Height) * Size * (1 - Age * 0.58), 0.85, 48.0);
    Strength := Opacity * 0.53 * UnitRange(Age * 8) * UnitRange((1 - Age) * 8);
    Left := Max(0, Floor(CenterX - Radius));
    Right := Min(Width - 1, Ceil(CenterX + Radius));
    Top := Max(0, Floor(CenterY - Radius));
    Bottom := Min(Height - 1, Ceil(CenterY + Radius));
    for Y := Top to Bottom do
    begin
      V := (Y + 0.5 - CenterY) / Radius;
      for X := Left to Right do
      begin
        U := (X + 0.5 - CenterX) / Radius;
        D2 := Sqr(U) + Sqr(V);
        if D2 >= 1.05 then Continue;
        Rim := UnitRange(1 - Abs(D2 - 0.72) * 3.3);
        Glint := UnitRange(1 - (Sqr(U + 0.34) + Sqr(V + 0.38)) * 12);
        Blend(X, Y, Strength * UnitRange(Rim * (0.55 - 0.22 * V) + Glint * 0.62));
      end;
    end;
  end;
end;

end.

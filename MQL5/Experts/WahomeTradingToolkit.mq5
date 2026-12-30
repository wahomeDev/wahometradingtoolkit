#property strict
#property version   "4.18"
#property description "Wahome Trading Toolkit - where time meets price. Session times, key levels and alerts"

//+------------------------------------------------------------------+
//| Wahome Trading Toolkit                                             |
//| Clock times are EAT (UTC+3), converted to broker server time.    |
//| ALERTS: price touching PDH/PDL/PWH/PWL (voice names the          |
//| instrument), and session times (announced by one chart only).    |
//| This EA never places trades.                                     |
//+------------------------------------------------------------------+

//--------------------------- INPUTS --------------------------------

enum ENUM_SERVER_DST { SERVER_DST_NONE, SERVER_DST_US, SERVER_DST_EUROPE };

input group "News warning (MT5 economic calendar)"
input bool ShowNewsPanel = true;              // US and Japan 3 star news panel
input bool NewsVoice = true;                  // Voice at 2 hours and 5 minutes before
input bool TestNewsOnStart = false;           // Show a sample panel and play a sample warning

input group "Sweeps and structure"
input bool ShowSweeps = true;                 // Mark sweeps of PDH / PDL and their legs
input bool SweepVoice = true;                 // Voice when a sweep candle closes
input bool SaveSetupLog = true;               // Save sweeps and SS to a CSV in MQL5\\Files
input int LegPivotBars = 1;                   // Candles each side of the previous high / low
input int SwingBars = 3;                      // Candles each side of a swing point

input group "History (backtesting)"
input int HistoryMaxDaysOnScreen = 20;        // History hides if more days are on screen

input group "Session Lines (Winter trading clock, EAT)"
input bool ShowSessionLines = true;           // Draw the 7 session lines
input bool ShowSessionLabels = true;          // Show the label beside each line
input int SessionDaysBack = 1;                // Previous days to draw (1 = yesterday)
input int SessionDaysAhead = 2;               // Days ahead to draw
input bool UseAutoServerOffset = true;        // Detect the broker server time automatically
input int ManualServerUtcOffsetHours = 2;     // Used only if auto-detect is off
input ENUM_SERVER_DST ServerClockRule = SERVER_DST_US; // Broker server summer-time rule

input group "Previous Day / Week Levels"
input bool ShowDailyLevels = true;            // PDH and PDL
input bool ShowWeeklyLevels = true;           // PWH and PWL
input bool ShowMidpoints = true;              // PDEQ and PWEQ
input bool ShowLevelPrices = false;           // Add the price after the abbreviation
input color DayLevelColor = clrDodgerBlue;
input color WeekLevelColor = clrOrchid;

input group "Alerts"
input bool EnableAlerts = true;               // Master switch for all alerts
input bool AlertOnLevels = true;              // Alert when price touches PDH, PDL, PWH, PWL
input bool AlertOnSessionTimes = true;        // Alert when a session line time is reached
input bool AlertOncePerLevel = true;         // One alert per level until a new day / week
input int AlertCooldownSeconds = 300;         // Minimum seconds between alerts for the same level
input int AlertTolerancePoints = 10;          // How close to the line counts as a touch
input bool AlertPopup = true;                 // Pop-up alert in MT5
input bool AlertSound = true;                 // Play a sound
input int SoundRepeatCount = 3;               // Times each alert sound plays
input int SoundGapSeconds = 5;                // Pause between repeats
input int DefaultClipSeconds = 4;             // Assumed length if it cannot be read
input string AlertSoundFile = "alert.wav";    // Default sound (MQL5\\Sounds)
input string SoundPDH = "pdh_alert.wav";      // PDH sound
input string SoundPDL = "pdl_alert.wav";      // PDL sound
input string SoundPWH = "pwh_alert.wav";      // PWH sound
input string SoundPWL = "pwl_alert.wav";      // PWL sound
input bool UseSessionVoices = true;           // Spoken clip for each session time
input bool TestVoiceOnStart = false;          // Fire a test PDH alert when attached
input bool AlertPush = false;                 // Push notification to the MT5 phone app
input bool AlertEmail = false;                // Email alert

//--------------------------- CONSTANTS -------------------------------

#define SESSION_PREFIX   "WTT_SES_"
#define LEVEL_PREFIX     "WTT_LVL_"
#define EAT_UTC_OFFSET   (3 * 3600)
#define SESSION_COUNT    7

long LastSessionDrawKey = -1;

// Session names at the top of the chart
string TopName[];
int    TopOffset[];   // pixels from the top

// Level index: 0 = PDH, 1 = PDL, 2 = PWH, 3 = PWL
string LevelKeys[4]  = {"PDH", "PDL", "PWH", "PWL"};
string LevelNames[4] = {"Previous Day High", "Previous Day Low",
                        "Previous Week High", "Previous Week Low"};
double LevelPrice[4] = {0.0, 0.0, 0.0, 0.0};
bool   LevelActive[4] = {false, false, false, false};
datetime LastLevelAlert[4] = {0, 0, 0, 0};

datetime SessionEventTime[];
string   SessionEventText[];
string   SessionEventSound[];
datetime AlertedSessionTimes[];

string SoundQueue[];
string CurrentSound = "";
int    PlaysLeft = 0;
ulong  NextPlayMs = 0;

void SetAlertLevel(int index, double price)
{
   LevelPrice[index] = price;
   LevelActive[index] = (price > 0.0);
}

void AddSessionEvent(datetime eventTime, string text, string soundFile)
{
   int n = ArraySize(SessionEventTime);
   ArrayResize(SessionEventTime, n + 1);
   ArrayResize(SessionEventText, n + 1);
   ArrayResize(SessionEventSound, n + 1);
   SessionEventTime[n] = eventTime;
   SessionEventText[n] = text;
   SessionEventSound[n] = soundFile;
}

//--------------------------- SESSION DEFINITIONS ---------------------

void GetSessionDef(int index, int &hour, int &minute, string &label,
                   color &lineColor, bool &shiftWithDST,
                   int &firstDow, int &lastDow)
{
   hour = 0;
   minute = 0;
   label = "";
   lineColor = clrSilver;
   shiftWithDST = true;
   firstDow = 1;
   lastDow = 5;

   switch(index)
   {
      case 0: hour = 3;  label = "Tokyo opens";  lineColor = clrWhite; shiftWithDST = false; break;
      case 1: hour = 11; label = "London opens"; lineColor = clrOrangeRed; break;
      case 2: hour = 12; label = "Tokyo closes"; lineColor = clrWhite; shiftWithDST = false; break;
      case 3: hour = 16; label = "New York opens / overlap begins"; lineColor = clrLimeGreen; break;
      case 4: hour = 17; minute = 30; label = "US stock market opens"; lineColor = clrLimeGreen; break;
      case 5: hour = 20; label = "London closes / overlap ends"; lineColor = clrOrangeRed; break;
      case 6:
         hour = 1;
         label = "New York closes";
         lineColor = clrLimeGreen;
         firstDow = 2;   // Tuesday 01:00 closes Monday
         lastDow = 6;    // Saturday 01:00 closes Friday
         break;
   }
}

string SessionSoundFile(int index)
{
   switch(index)
   {
      case 0: return "sess_tokyo_open.wav";
      case 1: return "sess_london_open.wav";
      case 2: return "sess_tokyo_close.wav";
      case 3: return "sess_ny_open.wav";
      case 4: return "sess_us_stock_open.wav";
      case 5: return "sess_london_close.wav";
      case 6: return "sess_ny_close.wav";
   }
   return "";
}

string SessionAbbrev(int index)
{
   switch(index)
   {
      case 0: return "AO";
      case 1: return "LO";
      case 2: return "AC";
      case 3: return "NYO";
      case 4: return "USO";
      case 5: return "LC";
      case 6: return "NYC";
   }
   return "";
}

//--------------------------- TIME CONVERSION -------------------------

long ServerUtcOffsetSeconds()
{
   if(!UseAutoServerOffset)
      return (long)ManualServerUtcOffsetHours * 3600;

   long diff = (long)TimeTradeServer() - (long)TimeGMT();
   return (long)(MathRound((double)diff / 900.0) * 900.0);
}

//--------------------------- TOP LABELS ------------------------------

string SessionTitle(int i)
{
   string full[]  = {"ASIA OPEN","LDN OPEN","ASIA CLOSE","NY OPEN","US STOCKS","LDN CLOSE","NY CLOSE"};
   return (PeriodSeconds(_Period) > 300) ? SessionAbbrev(i) : full[i];
}

void AddTopLabel(string name, datetime t, string text, color c, int offset)
{
   ObjectCreate(0, name, OBJ_TEXT, 0, t, ChartGetDouble(0, CHART_PRICE_MAX));
   ObjectSetString(0, name, OBJPROP_TEXT, text);
   ObjectSetString(0, name, OBJPROP_FONT, "Arial Bold");
   ObjectSetInteger(0, name, OBJPROP_FONTSIZE, 9);
   ObjectSetInteger(0, name, OBJPROP_COLOR, c);
   ObjectSetInteger(0, name, OBJPROP_ANCHOR, ANCHOR_LEFT_UPPER);
   ObjectSetInteger(0, name, OBJPROP_BACK, true);      // candles draw over it
   ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, name, OBJPROP_HIDDEN, true);

   int n = ArraySize(TopName);
   ArrayResize(TopName, n + 1);
   ArrayResize(TopOffset, n + 1);
   TopName[n] = name;
   TopOffset[n] = offset;
}

// Keep the names pinned to the top when the price scale changes
void PlaceTopLabels()
{
   double hi = ChartGetDouble(0, CHART_PRICE_MAX);
   double lo = ChartGetDouble(0, CHART_PRICE_MIN);
   long height = ChartGetInteger(0, CHART_HEIGHT_IN_PIXELS);
   if(height <= 0 || hi <= lo)
      return;

   double perPixel = (hi - lo) / (double)height;
   for(int i = 0; i < ArraySize(TopName); i++)
      ObjectSetDouble(0, TopName[i], OBJPROP_PRICE, hi - perPixel * TopOffset[i]);

   ChartRedraw(0);
}

//--------------------------- SUMMER TIME -----------------------------

datetime SundayOfMonth(int year, int month, int nth)   // nth = 0 means last Sunday
{
   MqlDateTime d;
   ZeroMemory(d);
   d.year = year; d.mon = month; d.day = 1;
   datetime first = StructToTime(d);
   TimeToStruct(first, d);
   int day = 1 + (7 - d.day_of_week) % 7;
   day += (nth > 0) ? (nth - 1) * 7 : 0;
   if(nth == 0)
      while(day + 7 <= 31) day += 7;   // used for March and October (31 days)
   return first + (day - 1) * 86400;
}

bool IsUsSummer(long day)
{
   MqlDateTime d;
   TimeToStruct((datetime)day, d);
   return day >= (long)SundayOfMonth(d.year, 3, 2) && day < (long)SundayOfMonth(d.year, 11, 1);
}

bool IsUkSummer(long day)
{
   MqlDateTime d;
   TimeToStruct((datetime)day, d);
   return day >= (long)SundayOfMonth(d.year, 3, 0) && day < (long)SundayOfMonth(d.year, 10, 0);
}

int ServerSummer(long day)
{
   if(ServerClockRule == SERVER_DST_US)     return IsUsSummer(day) ? 1 : 0;
   if(ServerClockRule == SERVER_DST_EUROPE) return IsUkSummer(day) ? 1 : 0;
   return 0;
}

// Broker offset that applied on a given date
long ServerOffsetOn(long day)
{
   long today = (long)TimeGMT() + EAT_UTC_OFFSET;
   return ServerUtcOffsetSeconds() + (ServerSummer(day) - ServerSummer(today)) * 3600;
}

//--------------------------- SESSION LINES ---------------------------

void DrawSessionDay(string prefix, long dayStart, bool visible, bool addEvents)
{
   MqlDateTime dt;
   TimeToStruct((datetime)dayStart, dt);
   long serverOffset = ServerOffsetOn(dayStart);

   for(int i = 0; i < SESSION_COUNT; i++)
   {
      int hour, minute, firstDow, lastDow;
      string label;
      color lineColor;
      bool shiftWithDST;

      GetSessionDef(i, hour, minute, label, lineColor, shiftWithDST, firstDow, lastDow);

      if(dt.day_of_week < firstDow || dt.day_of_week > lastDow)
         continue;

      // London follows UK summer time; New York follows US summer time
      int shiftHours = 0;
      if(shiftWithDST)
      {
         bool summer = (i == 1 || i == 5) ? IsUkSummer(dayStart) : IsUsSummer(dayStart);
         shiftHours = summer ? -1 : 0;
      }

      long eatEvent = dayStart + (long)hour * 3600 + (long)minute * 60 + (long)shiftHours * 3600;
      long serverEvent = eatEvent - EAT_UTC_OFFSET + serverOffset;

      int minutesOfDay = hour * 60 + minute + shiftHours * 60;
      minutesOfDay = ((minutesOfDay % 1440) + 1440) % 1440;
      string text = StringFormat("%02d:%02d %s", minutesOfDay / 60, minutesOfDay % 60, label);

      if(visible)
      {
         string id = IntegerToString(dayStart / 86400) + "_" + IntegerToString(i);
         string name = prefix + id;

         ObjectCreate(0, name, OBJ_VLINE, 0, (datetime)serverEvent, 0);
         ObjectSetInteger(0, name, OBJPROP_COLOR, lineColor);
         ObjectSetInteger(0, name, OBJPROP_STYLE, STYLE_DOT);
         ObjectSetInteger(0, name, OBJPROP_WIDTH, 1);
         ObjectSetInteger(0, name, OBJPROP_BACK, true);
         ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
         ObjectSetInteger(0, name, OBJPROP_HIDDEN, true);
         ObjectSetString(0, name, OBJPROP_TOOLTIP, text);

         if(ShowSessionLabels)
         {
            int row = (i == 2 || i == 4 || i == 6) ? 1 : 0;
            int top = 6 + row * 32;
            AddTopLabel(prefix + "T" + id + "_N", (datetime)serverEvent, " " + SessionTitle(i), lineColor, top);
            if(PeriodSeconds(_Period) <= 300)
               AddTopLabel(prefix + "T" + id + "_H", (datetime)serverEvent, " " + StringSubstr(text, 0, 5), lineColor, top + 14);
         }
      }

      if(addEvents)
         AddSessionEvent((datetime)serverEvent, text, SessionSoundFile(i));
   }
}

//--------------------------- HISTORY ---------------------------------

#define HISTORY_PREFIX "WTT_HIS_"
#define BUTTON_NAME    "WTT_BTN"

string HistoryKey = "";
int    BaseTopCount = 0;

string HistoryFlag() { return "WTT_HISON_" + IntegerToString(ChartID()); }
bool HistoryOn()     { return GlobalVariableCheck(HistoryFlag()) && GlobalVariableGet(HistoryFlag()) > 0; }

void DrawButton(string caption)
{
   if(PeriodSeconds(_Period) > 3600)
   {
      ObjectDelete(0, BUTTON_NAME);
      return;
   }
   if(ObjectFind(0, BUTTON_NAME) < 0)
      ObjectCreate(0, BUTTON_NAME, OBJ_BUTTON, 0, 0, 0);
   ObjectSetInteger(0, BUTTON_NAME, OBJPROP_CORNER, CORNER_LEFT_LOWER);
   ObjectSetInteger(0, BUTTON_NAME, OBJPROP_XDISTANCE, 10);
   ObjectSetInteger(0, BUTTON_NAME, OBJPROP_YDISTANCE, 40);
   ObjectSetInteger(0, BUTTON_NAME, OBJPROP_XSIZE, 130);
   ObjectSetInteger(0, BUTTON_NAME, OBJPROP_YSIZE, 24);
   ObjectSetInteger(0, BUTTON_NAME, OBJPROP_BGCOLOR, clrDimGray);
   ObjectSetInteger(0, BUTTON_NAME, OBJPROP_COLOR, clrWhite);
   ObjectSetInteger(0, BUTTON_NAME, OBJPROP_FONTSIZE, 9);
   ObjectSetInteger(0, BUTTON_NAME, OBJPROP_STATE, false);
   ObjectSetString(0, BUTTON_NAME, OBJPROP_TEXT, caption);
}

void HistoryLine(string key, datetime t1, datetime t2, double price,
                 color c, ENUM_LINE_STYLE style, int width)
{
   if(price <= 0.0)
      return;
   string name = HISTORY_PREFIX + key + IntegerToString((long)t1);
   ObjectCreate(0, name, OBJ_TREND, 0, t1, price, t2, price);
   ObjectSetInteger(0, name, OBJPROP_COLOR, c);
   ObjectSetInteger(0, name, OBJPROP_STYLE, style);
   ObjectSetInteger(0, name, OBJPROP_WIDTH, width);
   ObjectSetInteger(0, name, OBJPROP_RAY_RIGHT, false);
   ObjectSetInteger(0, name, OBJPROP_BACK, true);
   ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, name, OBJPROP_HIDDEN, true);
   ObjectSetString(0, name, OBJPROP_TOOLTIP, key + " " + DoubleToString(price, _Digits));

   string tag = name + "_TXT";
   ObjectCreate(0, tag, OBJ_TEXT, 0, t1, price);
   ObjectSetString(0, tag, OBJPROP_TEXT, key);
   ObjectSetInteger(0, tag, OBJPROP_FONTSIZE, 8);
   ObjectSetInteger(0, tag, OBJPROP_COLOR, c);
   ObjectSetInteger(0, tag, OBJPROP_ANCHOR, ANCHOR_LEFT_LOWER);
   ObjectSetInteger(0, tag, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, tag, OBJPROP_HIDDEN, true);
}

// Past levels for every day or week on screen (current one is drawn separately)
void HistoryLevels(ENUM_TIMEFRAMES tf, datetime from, datetime to, long span,
                   string hi, string lo, string mid, color c,
                   ENUM_LINE_STYLE style, int width)
{
   int oldest = iBarShift(_Symbol, tf, from);
   int newest = MathMax(1, iBarShift(_Symbol, tf, to));
   for(int i = oldest; i >= newest; i--)
   {
      datetime t1 = iTime(_Symbol, tf, i);
      double h = iHigh(_Symbol, tf, i + 1);
      double l = iLow(_Symbol, tf, i + 1);
      if(t1 <= 0 || h <= 0.0 || l <= 0.0)
         continue;
      datetime t2 = t1 + (datetime)span;
      HistoryLine(hi, t1, t2, h, c, style, width);
      HistoryLine(lo, t1, t2, l, c, style, width);
      if(ShowMidpoints)
         HistoryLine(mid, t1, t2, (h + l) / 2.0, c, STYLE_DOT, 1);
   }
}

// Draws only what is on screen, so a year of history stays light
void DrawHistory()
{
   bool on = HistoryOn() && PeriodSeconds(_Period) <= 3600;
   datetime from = 0, to = 0;
   string key = "off";

   if(on)
   {
      int first = (int)ChartGetInteger(0, CHART_FIRST_VISIBLE_BAR);
      int shown = (int)ChartGetInteger(0, CHART_VISIBLE_BARS);
      from = iTime(_Symbol, _Period, first);
      to = iTime(_Symbol, _Period, MathMax(0, first - shown));
      key = IntegerToString((long)from / 86400) + "_" + IntegerToString((long)to / 86400);
   }

   if(key == HistoryKey)
      return;
   HistoryKey = key;

   ObjectsDeleteAll(0, HISTORY_PREFIX);
   ArrayResize(TopName, BaseTopCount);
   ArrayResize(TopOffset, BaseTopCount);

   bool tooWide = on && (to - from) / 86400 > HistoryMaxDaysOnScreen;
   DrawButton(!on ? "SHOW HISTORY" : (tooWide ? "HIDE (ZOOM IN)" : "HIDE HISTORY"));

   if(on && !tooWide && from > 0)
   {
      long eatNow = (long)TimeGMT() + EAT_UTC_OFFSET;
      // Days from here on are already drawn by the normal view
      long cutoff = eatNow - (eatNow % 86400) - (long)MathMax(0, SessionDaysBack) * 86400;
      long start = (long)from - ((long)from % 86400) - 86400;

      for(long day = start; day <= (long)to + 86400 && day < cutoff; day += 86400)
      {
         DrawSessionDay(HISTORY_PREFIX, day, ShowSessionLines, false);
      }

      int oldestDay = iBarShift(_Symbol, PERIOD_D1, from);
      int newestDay = MathMax(MathMax(0, SessionDaysBack) + 1, iBarShift(_Symbol, PERIOD_D1, to));
      for(int d = oldestDay; d >= newestDay; d--)
         DaySweeps(HISTORY_PREFIX, d, false);

      if(ShowDailyLevels)
         HistoryLevels(PERIOD_D1, from, to, 86400, "PDH", "PDL", "PDEQ",
                       DayLevelColor, STYLE_DASH, 1);
      if(ShowWeeklyLevels)
         HistoryLevels(PERIOD_W1, from, to, 7 * 86400, "PWH", "PWL", "PWEQ",
                       WeekLevelColor, STYLE_SOLID, 2);
   }

   PlaceTopLabels();
   ChartRedraw(0);
}

void DrawSessionLines()
{
   ObjectsDeleteAll(0, SESSION_PREFIX);
   ArrayResize(SessionEventTime, 0);
   ArrayResize(SessionEventText, 0);
   ArrayResize(SessionEventSound, 0);
   ArrayResize(TopName, 0);
   ArrayResize(TopOffset, 0);

   ChartSetInteger(0, CHART_SHOW_OBJECT_DESCR, false);
   ChartSetInteger(0, CHART_FOREGROUND, false);

   bool visible = ShowSessionLines && PeriodSeconds(_Period) <= 3600;

   long eatNow = (long)TimeGMT() + EAT_UTC_OFFSET;
   long todayStart = eatNow - (eatNow % 86400);
   LastSessionDrawKey = eatNow / 86400;

   for(int d = -MathMax(0, SessionDaysBack); d <= MathMax(0, SessionDaysAhead); d++)
      DrawSessionDay(SESSION_PREFIX, todayStart + (long)d * 86400, visible, true);

   BaseTopCount = ArraySize(TopName);
   HistoryKey = "";
   DrawHistory();

   PlaceTopLabels();
   ChartRedraw(0);
}

//--------------------------- LEVELS ----------------------------------

void RemoveLevel(string key)
{
   ObjectDelete(0, LEVEL_PREFIX + key);
   ObjectDelete(0, LEVEL_PREFIX + key + "_TXT");
}

void DrawLevelLine(string key, string title, double price,
                   datetime time1, datetime time2,
                   color lineColor, ENUM_LINE_STYLE style, int width)
{
   if(price <= 0.0 || time1 <= 0)
   {
      RemoveLevel(key);
      return;
   }

   string lineName = LEVEL_PREFIX + key;
   string textName = LEVEL_PREFIX + key + "_TXT";
   string text = key;
   if(ShowLevelPrices)
      text += " " + DoubleToString(price, _Digits);
   string tip = key + " " + title + " " + DoubleToString(price, _Digits);

   if(ObjectFind(0, lineName) < 0)
      ObjectCreate(0, lineName, OBJ_TREND, 0, time1, price, time2, price);

   ObjectMove(0, lineName, 0, time1, price);
   ObjectMove(0, lineName, 1, time2, price);
   ObjectSetInteger(0, lineName, OBJPROP_COLOR, lineColor);
   ObjectSetInteger(0, lineName, OBJPROP_STYLE, style);
   ObjectSetInteger(0, lineName, OBJPROP_WIDTH, width);
   ObjectSetInteger(0, lineName, OBJPROP_RAY_RIGHT, false);
   ObjectSetInteger(0, lineName, OBJPROP_RAY_LEFT, false);
   ObjectSetInteger(0, lineName, OBJPROP_BACK, true);
   ObjectSetInteger(0, lineName, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, lineName, OBJPROP_HIDDEN, true);
   ObjectSetString(0, lineName, OBJPROP_TOOLTIP, tip);

   if(ObjectFind(0, textName) < 0)
      ObjectCreate(0, textName, OBJ_TEXT, 0, time1, price);

   ObjectMove(0, textName, 0, time1, price);
   ObjectSetString(0, textName, OBJPROP_TEXT, text);
   ObjectSetString(0, textName, OBJPROP_FONT, "Arial");
   ObjectSetInteger(0, textName, OBJPROP_FONTSIZE, 8);
   ObjectSetInteger(0, textName, OBJPROP_COLOR, lineColor);
   ObjectSetInteger(0, textName, OBJPROP_ANCHOR, ANCHOR_LEFT_LOWER);
   ObjectSetInteger(0, textName, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, textName, OBJPROP_HIDDEN, true);
}

void DrawLevels()
{
   double pdh = 0.0, pdl = 0.0, pwh = 0.0, pwl = 0.0;

   if(ShowDailyLevels)
   {
      datetime dayStart = iTime(_Symbol, PERIOD_D1, 0);
      pdh = iHigh(_Symbol, PERIOD_D1, 1);
      pdl = iLow(_Symbol, PERIOD_D1, 1);

      DrawLevelLine("PDH", "Previous Day High", pdh, dayStart, dayStart + 86400,
                    DayLevelColor, STYLE_DASH, 1);
      DrawLevelLine("PDL", "Previous Day Low", pdl, dayStart, dayStart + 86400,
                    DayLevelColor, STYLE_DASH, 1);

      if(ShowMidpoints && pdh > 0.0 && pdl > 0.0)
         DrawLevelLine("PDEQ", "Previous Day Midpoint", (pdh + pdl) / 2.0,
                       dayStart, dayStart + 86400, DayLevelColor, STYLE_DOT, 1);
      else
         RemoveLevel("PDEQ");
   }
   else
   {
      RemoveLevel("PDH");
      RemoveLevel("PDL");
      RemoveLevel("PDEQ");
   }

   if(ShowWeeklyLevels)
   {
      datetime weekStart = iTime(_Symbol, PERIOD_W1, 0);
      pwh = iHigh(_Symbol, PERIOD_W1, 1);
      pwl = iLow(_Symbol, PERIOD_W1, 1);

      DrawLevelLine("PWH", "Previous Week High", pwh, weekStart,
                    weekStart + 7 * 86400, WeekLevelColor, STYLE_SOLID, 2);
      DrawLevelLine("PWL", "Previous Week Low", pwl, weekStart,
                    weekStart + 7 * 86400, WeekLevelColor, STYLE_SOLID, 2);

      if(ShowMidpoints && pwh > 0.0 && pwl > 0.0)
         DrawLevelLine("PWEQ", "Previous Week Midpoint", (pwh + pwl) / 2.0,
                       weekStart, weekStart + 7 * 86400,
                       WeekLevelColor, STYLE_DOT, 2);
      else
         RemoveLevel("PWEQ");
   }
   else
   {
      RemoveLevel("PWH");
      RemoveLevel("PWL");
      RemoveLevel("PWEQ");
   }

   SetAlertLevel(0, pdh);
   SetAlertLevel(1, pdl);
   SetAlertLevel(2, pwh);
   SetAlertLevel(3, pwl);

   ChartRedraw(0);
}

//--------------------------- SOUND -----------------------------------

// Prefer a clip in MQL5\Files, else fall back to MQL5\Sounds
string FromFiles(string file)
{
   if(file != "" && FileIsExist(file))
      return "\\Files\\" + file;
   return file;
}

// Map broker symbol names (suffixes, aliases) to clip names
string InstrumentKey()
{
   string s = _Symbol;
   StringToUpper(s);
   string alias[] = {"XAU","GOLD","NAS100","US100","USTEC","NDX","US30","DJ30","WS30",
                     "GER40","DE40","GER30","DE30","JP225","JPN225","NI225",
                     "EURUSD","USDJPY","GBPUSD","USDCHF","BTC"};
   string key[]   = {"XAUUSD","XAUUSD","NAS100","NAS100","NAS100","NAS100","US30","US30","US30",
                     "GER40","GER40","GER40","GER40","JP225","JP225","JP225",
                     "EURUSD","USDJPY","GBPUSD","USDCHF","BTCUSD"};
   for(int i = 0; i < ArraySize(alias); i++)
      if(StringFind(s, alias[i]) >= 0)
         return key[i];
   return _Symbol;
}

// Instrument clip first, e.g. XAUUSD_pdh_alert.wav
string LevelSoundFile(int index)
{
   string base = "";
   switch(index)
   {
      case 0: base = SoundPDH; break;
      case 1: base = SoundPDL; break;
      case 2: base = SoundPWH; break;
      case 3: base = SoundPWL; break;
   }

   string own = InstrumentKey() + "_" + base;
   if(base != "" && FileIsExist(own))
      return "\\Files\\" + own;

   return FromFiles(base);
}

int ClipLengthMs(string file)
{
   // Read the real length of WAV files kept in MQL5\Files
   if(StringFind(file, "\\Files\\") == 0)
   {
      int h = FileOpen(StringSubstr(file, 7), FILE_READ | FILE_BIN | FILE_SHARE_READ);
      if(h != INVALID_HANDLE)
      {
         ulong size = FileSize(h);
         FileSeek(h, 28, SEEK_SET);
         int rate = FileReadInteger(h, INT_VALUE);   // bytes per second
         FileClose(h);
         if(rate > 0 && size > 44)
            return (int)((size - 44) * 1000 / rate);
      }
   }

   if(file == "pdh_alert.wav")          return 4100;
   if(file == "pdl_alert.wav")          return 4500;
   if(file == "pwh_alert.wav")          return 4650;
   if(file == "pwl_alert.wav")          return 4650;
   if(file == "sess_tokyo_open.wav")    return 3800;
   if(file == "sess_london_open.wav")   return 3650;
   if(file == "sess_tokyo_close.wav")   return 3900;
   if(file == "sess_ny_open.wav")       return 5750;
   if(file == "sess_us_stock_open.wav") return 4750;
   if(file == "sess_london_close.wav")  return 5450;
   if(file == "sess_ny_close.wav")      return 4000;

   return MathMax(1, DefaultClipSeconds) * 1000;
}

void QueueSound(string file)
{
   int n = ArraySize(SoundQueue);
   ArrayResize(SoundQueue, n + 1);
   SoundQueue[n] = file;
}

// Only one chart may speak at a time
bool ClaimSpeaker(string file)
{
   string name = "WTT_BUSY";
   GlobalVariableTemp(name);
   double until = GlobalVariableGet(name);
   double now = (double)GetTickCount64();
   if(now < until)
      return false;

   int repeats = MathMax(1, SoundRepeatCount);
   double total = (double)repeats * ClipLengthMs(file) +
                  (repeats - 1) * MathMax(0, SoundGapSeconds) * 1000;
   return GlobalVariableSetOnCondition(name, now + total, until);
}

void ServiceSoundQueue()
{
   ulong now = GetTickCount64();

   if(CurrentSound == "")
   {
      int n = ArraySize(SoundQueue);
      if(n == 0)
         return;

      if(!ClaimSpeaker(SoundQueue[0]))
         return;   // another chart is speaking

      CurrentSound = SoundQueue[0];
      for(int i = 1; i < n; i++)
         SoundQueue[i - 1] = SoundQueue[i];
      ArrayResize(SoundQueue, n - 1);

      PlaysLeft = MathMax(1, SoundRepeatCount);
      NextPlayMs = now;
   }

   if(now < NextPlayMs)
      return;

   if(PlaysLeft > 0)
   {
      PlaySound(CurrentSound);
      PlaysLeft--;
      NextPlayMs = now + (ulong)ClipLengthMs(CurrentSound);
      if(PlaysLeft > 0)
         NextPlayMs += (ulong)(MathMax(0, SoundGapSeconds) * 1000);
   }
   else
      CurrentSound = "";
}

//--------------------------- ALERTS ----------------------------------

void SendWttAlert(string message, string soundFile = "")
{
   string full = "Wahome Trading Toolkit: " + message;
   string file = (soundFile != "") ? soundFile : AlertSoundFile;

   Print(full, " [sound: ", file, "]");

   if(AlertPopup)
      Alert(full);

   if(AlertSound)
   {
      QueueSound(file);
      ServiceSoundQueue();
   }

   if(AlertPush)
      SendNotification(full);

   if(AlertEmail)
      SendMail("Wahome Trading Toolkit Alert", full);
}

void CheckLevelAlerts()
{
   if(!EnableAlerts || !AlertOnLevels)
      return;

   MqlTick tick;
   if(!SymbolInfoTick(_Symbol, tick) || tick.bid <= 0.0)
      return;

   static datetime levelsDay = 0;
   datetime today = iTime(_Symbol, PERIOD_D1, 0);
   if(today != levelsDay)
   {
      levelsDay = today;
      DrawLevels();
   }

   double price = tick.bid;
   static double previousPrice = 0.0;
   double tolerance = AlertTolerancePoints * _Point;

   for(int i = 0; i < 4; i++)
   {
      if(!LevelActive[i])
         continue;

      double level = LevelPrice[i];
      bool touched = (MathAbs(price - level) <= tolerance);

      if(!touched && previousPrice > 0.0)
         touched = (previousPrice < level && price >= level) ||
                   (previousPrice > level && price <= level);

      if(!touched)
         continue;

      datetime now = TimeCurrent();

      if(AlertOncePerLevel)
      {
         // Day levels (0,1) reset daily, week levels (2,3) reset weekly.
         // Stored in the terminal, so restarts and timeframe changes don't repeat it.
         datetime period = iTime(_Symbol, i < 2 ? PERIOD_D1 : PERIOD_W1, 0);
         string hit = "WTT_HIT_" + _Symbol + "_" + LevelKeys[i];

         if(GlobalVariableCheck(hit) && GlobalVariableGet(hit) == (double)period)
            continue;

         GlobalVariableSet(hit, (double)period);
      }
      else if(LastLevelAlert[i] != 0 && (now - LastLevelAlert[i]) < AlertCooldownSeconds)
         continue;

      LastLevelAlert[i] = now;

      SendWttAlert(_Symbol + ": price touched " + LevelKeys[i] + " " +
                   LevelNames[i] + " at " + DoubleToString(level, _Digits),
                   LevelSoundFile(i));
   }

   previousPrice = price;
}

bool SessionAlreadyAlerted(datetime eventTime)
{
   for(int i = 0; i < ArraySize(AlertedSessionTimes); i++)
      if(AlertedSessionTimes[i] == eventTime)
         return true;
   return false;
}

void CheckSessionAlerts()
{
   if(!EnableAlerts || !AlertOnSessionTimes)
      return;

   datetime now = TimeTradeServer();

   for(int i = 0; i < ArraySize(SessionEventTime); i++)
   {
      datetime eventTime = SessionEventTime[i];

      if(eventTime > now || now - eventTime > 120)
         continue;

      if(SessionAlreadyAlerted(eventTime))
         continue;

      int count = ArraySize(AlertedSessionTimes);
      ArrayResize(AlertedSessionTimes, count + 1);
      AlertedSessionTimes[count] = eventTime;

      // First chart to get here announces it for all charts
      string g = "WTT_SESSION_LAST";
      GlobalVariableTemp(g);
      double prev = GlobalVariableGet(g);
      if(prev == (double)eventTime ||
         !GlobalVariableSetOnCondition(g, (double)eventTime, prev))
         continue;

      SendWttAlert("SESSION: " + SessionEventText[i],
                   UseSessionVoices ? FromFiles(SessionEventSound[i]) : "");
   }
}

//--------------------------- CHART MARKS -----------------------------

#define DAY_PREFIX  "WTT_DAY_"
#define MS_PREFIX   "WTT_MS_"
#define MS_BUTTON   "WTT_BTN_MS"

void PlainObject(string name)
{
   ObjectSetInteger(0, name, OBJPROP_BACK, true);
   ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, name, OBJPROP_HIDDEN, true);
}

void SmallText(string name, datetime t, double price, string text, color c, ENUM_ANCHOR_POINT anchor)
{
   if(ObjectFind(0, name) < 0)
      ObjectCreate(0, name, OBJ_TEXT, 0, t, price);
   ObjectMove(0, name, 0, t, price);
   ObjectSetString(0, name, OBJPROP_TEXT, text);
   ObjectSetString(0, name, OBJPROP_FONT, "Arial Bold");
   ObjectSetInteger(0, name, OBJPROP_FONTSIZE, 8);
   ObjectSetInteger(0, name, OBJPROP_COLOR, c);
   ObjectSetInteger(0, name, OBJPROP_ANCHOR, anchor);
   ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, name, OBJPROP_HIDDEN, true);
}

//--------------------------- LIQUIDITY SWEEPS ------------------------

void SweepAlert(bool isHigh, datetime day)
{
   string level = isHigh ? "PDH" : "PDL";
   string g = "WTT_SWP_" + _Symbol + "_" + level;
   if(GlobalVariableCheck(g) && GlobalVariableGet(g) == (double)day)
      return;
   GlobalVariableSet(g, (double)day);

   string base = isHigh ? "pdh_sweep.wav" : "pdl_sweep.wav";
   string own = InstrumentKey() + "_" + base;
   SendWttAlert(_Symbol + ": liquidity sweep of " + level,
                FileIsExist(own) ? "\\Files\\" + own : FromFiles(base));
}

void DottedLine(string name, datetime t1, double p1, datetime t2, double p2, color c, string tip)
{
   if(ObjectFind(0, name) < 0)
      ObjectCreate(0, name, OBJ_TREND, 0, t1, p1, t2, p2);
   ObjectMove(0, name, 0, t1, p1);
   ObjectMove(0, name, 1, t2, p2);
   ObjectSetInteger(0, name, OBJPROP_COLOR, c);
   ObjectSetInteger(0, name, OBJPROP_STYLE, STYLE_DOT);
   ObjectSetInteger(0, name, OBJPROP_WIDTH, 1);
   ObjectSetInteger(0, name, OBJPROP_RAY_RIGHT, false);
   ObjectSetString(0, name, OBJPROP_TOOLTIP, tip);
   PlainObject(name);
}

int ClosedCount(const MqlRates &r[], int n, ENUM_TIMEFRAMES tf)
{
   int closed = n;
   while(closed > 0 && r[closed - 1].time + PeriodSeconds(tf) > TimeCurrent())
      closed--;
   return closed;
}

// The leg follows the chart: M5 chart uses M5, M15 chart uses M15
ENUM_TIMEFRAMES LegTF()
{
   return (PeriodSeconds(_Period) <= 900) ? (ENUM_TIMEFRAMES)_Period : PERIOD_M15;
}

// Start of the leg: the previous high (PDL sweep) or previous low (PDH sweep)
int LegStart(const MqlRates &l[], int from, int count, bool isHigh)
{
   int k = MathMax(1, LegPivotBars);
   for(int j = from - 1; j >= k; j--)
   {
      bool pivot = true;
      for(int x = 1; x <= k && pivot; x++)
      {
         if(j + x >= count)
            break;
         if(isHigh ? (l[j].low > l[j - x].low || l[j].low > l[j + x].low)
                   : (l[j].high < l[j - x].high || l[j].high < l[j + x].high))
            pivot = false;
      }
      if(pivot)
         return j;
   }
   return -1;
}

//--------------------------- SETUP LOG -------------------------------

#define EXPORT_BUTTON "WTT_BTN_EX"
#define LOG_HEADER "Date,Level,Instrument,Timeframe,Sweep time EAT,Session,Leg size,SS,SS time EAT,Hours left,FVG,FVG top,FVG bottom,Displacement,Retest,Retest time EAT,Entry,Stop,Best R,Worst R,1R,2R,3R,Spread"
bool   Exporting = false;       // collect rows only: no drawing, no voice
string ExportRows[];
int    ExportSkipped = 0;       // days with no candle data

string EatText(datetime serverTime, long day, string &session)
{
   long eat = (long)serverTime - ServerOffsetOn(day) + EAT_UTC_OFFSET;
   MqlDateTime t;
   TimeToStruct((datetime)eat, t);

   int uk = IsUkSummer(eat) ? 1 : 0;
   int us = IsUsSummer(eat) ? 1 : 0;
   int h = t.hour;
   if(h >= 16 - us || h < 1 - us)  session = "New York";
   else if(h >= 11 - uk)           session = "London";
   else if(h >= 3)                 session = "Asia";
   else                            session = "Off session";

   return StringFormat("%02d:%02d", t.hour, t.min);
}

// FVG after the sweep, the retest, and what price did next.
// Entry = near edge of the FVG, stop = sweep tip, followed for 24 hours of candles.
// If one candle touches both stop and target, the stop is counted.
string FvgStats(const MqlRates &l[], int closed, datetime day, bool isHigh, int tip, int shift)
{
   string none = ",,,,,,,,,,,,,";   // FVG top ... Spread
   if(shift < 0)
      return "," + none;

   // first gap after the sweep tip whose middle candle is no later than SS
   int c = -1;
   for(int q = tip + 2; q <= shift + 1 && q < closed && c < 0; q++)
      if(isHigh ? l[q].high < l[q - 2].low : l[q].low > l[q - 2].high)
         c = q;

   // displacement: biggest body on the way to SS against the 20 candles before
   double biggest = 0, average = 0;
   for(int q = tip; q <= shift; q++)
      biggest = MathMax(biggest, MathAbs(l[q].close - l[q].open));
   int count = 0;
   for(int q = tip - 1; q >= 0 && count < 20; q--, count++)
      average += MathAbs(l[q].close - l[q].open);
   string disp = (count > 0 && average > 0) ? DoubleToString(biggest / (average / count), 1) : "";

   if(c < 0)
      return ",No,,," + disp + ",,,,,,,,,,";

   double edge = isHigh ? l[c - 2].low : l[c - 2].high;   // far edge
   double entry = isHigh ? l[c].high : l[c].low;          // near edge
   double top = MathMax(edge, entry), bottom = MathMin(edge, entry);
   string head = ",Yes," + DoubleToString(top, _Digits) + "," + DoubleToString(bottom, _Digits) + "," + disp + ",";

   int e = -1;
   for(int q = MathMax(c, shift) + 1; q < closed && l[q].time < day + 86400 && e < 0; q++)
      if(isHigh ? l[q].high >= entry : l[q].low <= entry)
         e = q;

   if(e < 0)
      return head + (TimeCurrent() >= day + 86400 ? "No" : "Waiting") + ",,,,,,,,,";

   double stop = isHigh ? l[tip].high : l[tip].low;
   double risk = MathAbs(entry - stop);
   if(risk <= 0)
      return head + "Yes,,,,,,,,,";

   int bars = 86400 / PeriodSeconds(LegTF());
   double best = 0, worst = 0;
   bool stopped = false;
   bool hit[3] = {false, false, false};
   int q = e;
   for(; q < closed && q < e + bars && !stopped; q++)
   {
      double against = isHigh ? l[q].high - entry : entry - l[q].low;
      double forward = isHigh ? entry - l[q].low : l[q].high - entry;
      worst = MathMax(worst, MathMin(against / risk, 1.0));
      if(against >= risk)
      {
         stopped = true;
         break;
      }
      if(q == e)
         continue;   // the order inside the entry candle is unknown
      best = MathMax(best, forward / risk);
      for(int t = 0; t < 3; t++)
         if(forward >= (t + 1) * risk)
            hit[t] = true;
   }

   bool finished = stopped || q >= e + bars;
   string targets = "";
   for(int t = 0; t < 3; t++)
      targets += "," + (hit[t] ? "Win" : (stopped ? "Loss" : (finished ? "Neither" : "Open")));

   string session = "";
   return head + "Yes," + EatText(l[e].time, (long)day, session) + "," +
          DoubleToString(entry, _Digits) + "," + DoubleToString(stop, _Digits) + "," +
          DoubleToString(best, 2) + "," + DoubleToString(worst, 2) + targets + "," +
          DoubleToString(l[e].spread * _Point, _Digits);
}

// One row per day and level, updated when the structure shift appears
void LogSetup(datetime day, bool isHigh, datetime sweepTime, double legSize, datetime shiftTime, string fvg)
{
   if(!SaveSetupLog && !Exporting)
      return;

   string tf = StringSubstr(EnumToString(LegTF()), 7);   // M5, M15
   string file = "SetupLogV2_" + _Symbol + "_" + tf + ".csv";
   string key = TimeToString(day, TIME_DATE) + "," + (isHigh ? "PDH" : "PDL") + ",";

   string session = "", other = "";
   string swept = EatText(sweepTime, (long)day, session);
   string shifted = (shiftTime > 0) ? EatText(shiftTime, (long)day, other) : "";
   string result = (shiftTime > 0) ? "Yes" : (TimeCurrent() >= day + 86400 ? "No" : "Waiting");

   string row = key + _Symbol + "," + tf + "," + swept + "," + session + "," +
                DoubleToString(legSize, _Digits) + "," + result + "," + shifted + "," +
                DoubleToString((day + 86400 - sweepTime) / 3600.0, 1) + fvg;

   if(Exporting)
   {
      int e = ArraySize(ExportRows);
      ArrayResize(ExportRows, e + 1, 500);
      ExportRows[e] = row;
      return;
   }

   string lines[];
   int n = 0, found = -1;
   int h = FileOpen(file, FILE_READ | FILE_TXT | FILE_ANSI | FILE_SHARE_READ);
   if(h != INVALID_HANDLE)
   {
      while(!FileIsEnding(h))
      {
         string line = FileReadString(h);
         if(line == "")
            continue;
         ArrayResize(lines, n + 1);
         lines[n] = line;
         if(StringFind(line, key) == 0)
            found = n;
         n++;
      }
      FileClose(h);
   }
   else if(FileIsExist(file))
      return;   // open in another program: do not overwrite it

   if(found >= 0 && lines[found] == row)
      return;

   if(n == 0)
   {
      ArrayResize(lines, 1);
      lines[0] = LOG_HEADER;
      n = 1;
   }
   if(found < 0)
   {
      ArrayResize(lines, n + 1);
      found = n;
      n++;
   }
   lines[found] = row;

   h = FileOpen(file, FILE_WRITE | FILE_TXT | FILE_ANSI);
   if(h == INVALID_HANDLE)
      return;   // usually open in Excel; it is retried on the next refresh
   for(int i = 0; i < n; i++)
      FileWriteString(h, lines[i] + "\r\n");
   FileClose(h);
}

// First time today that PDH or PDL is taken (a wick counts), its leg,
// and the structure shift (a candle CLOSE beyond the start of the leg).
// Everything uses the chart's own timeframe.
void OneSweep(string id, const MqlRates &l[], int ln, datetime day, double level,
              bool isHigh, bool alert)
{
   int closed = ClosedCount(l, ln, LegTF());
   int first = -1;

   for(int q = 1; q < closed; q++)
   {
      if(l[q].time < day || l[q].time >= day + 86400)
         continue;

      // a day that opens beyond the level has already taken it
      if(l[q - 1].time < day && (isHigh ? l[q].open >= level : l[q].open <= level))
         return;

      if(isHigh ? l[q].high > level : l[q].low < level)
      {
         first = q;
         break;
      }
   }
   if(first < 0)
      return;

   int start = LegStart(l, first, closed, isHigh);
   double origin = 0;
   if(start >= 0)
      origin = isHigh ? l[start].low : l[start].high;

   // the tip keeps moving until the shift, or the end of the day
   int tip = first, shift = -1;
   for(int q = first; q < closed && l[q].time < day + 86400; q++)
   {
      if(isHigh ? l[q].high > l[tip].high : l[q].low < l[tip].low)
         tip = q;
      if(start >= 0 && (isHigh ? l[q].close < origin : l[q].close > origin))
      {
         shift = q;
         break;
      }
   }

   double tipPrice = isHigh ? l[tip].high : l[tip].low;
   LogSetup(day, isHigh, l[first].time, start >= 0 ? MathAbs(tipPrice - origin) : 0.0,
            shift >= 0 ? l[shift].time : 0,
            FvgStats(l, closed, day, isHigh, tip, start >= 0 ? shift : -1));
   if(Exporting)
      return;
   SmallText(id, l[tip].time, tipPrice, "SP", clrGold, isHigh ? ANCHOR_LOWER : ANCHOR_UPPER);

   if(alert && SweepVoice && EnableAlerts && l[first].time == iTime(_Symbol, LegTF(), 1))
      SweepAlert(isHigh, day);

   if(start < 0)
      return;

   DottedLine(id + "LEG", l[start].time, origin, l[tip].time, tipPrice, clrGold,
              "Sweep leg " + DoubleToString(MathAbs(tipPrice - origin), _Digits));

   if(shift >= 0)
   {
      color tone = isHigh ? clrSandyBrown : clrAqua;
      DottedLine(id + "SSL", l[start].time, origin, l[shift].time, origin, tone, "Structure shift level");
      SmallText(id + "SS", l[shift].time, origin, "SS", tone, isHigh ? ANCHOR_UPPER : ANCHOR_LOWER);
   }
}

// d = daily bar index (0 = today)
void DaySweeps(string prefix, int d, bool alert)
{
   if(!ShowSweeps)
      return;

   datetime day = iTime(_Symbol, PERIOD_D1, d);
   double pdh = iHigh(_Symbol, PERIOD_D1, d + 1);
   double pdl = iLow(_Symbol, PERIOD_D1, d + 1);
   if(day <= 0 || pdh <= 0.0 || pdl <= 0.0)
      return;

   // earlier candles give the leg its start
   MqlRates l[];
   int ln = CopyRates(_Symbol, LegTF(), day - 4 * 86400, day + 5 * 86400 - 1, l);
   if(ln < 2)
   {
      if(Exporting)
         ExportSkipped++;
      return;
   }

   string id = prefix + "SW" + IntegerToString((long)day);
   OneSweep(id + "H", l, ln, day, pdh, true, alert);
   OneSweep(id + "L", l, ln, day, pdl, false, alert);
}

// Today and the recent days shown in the normal view
void DrawRecentDays()
{
   long eatNow = (long)TimeGMT() + EAT_UTC_OFFSET;
   long today = eatNow - (eatNow % 86400);

   for(int d = 0; d <= MathMax(0, SessionDaysBack); d++)
   {
      DaySweeps(DAY_PREFIX, d, d == 0);
   }
}

//--------------------------- ONE YEAR EXPORT -------------------------

void ExportButton()
{
   if(ObjectFind(0, EXPORT_BUTTON) < 0)
      ObjectCreate(0, EXPORT_BUTTON, OBJ_BUTTON, 0, 0, 0);
   ObjectSetInteger(0, EXPORT_BUTTON, OBJPROP_CORNER, CORNER_LEFT_LOWER);
   ObjectSetInteger(0, EXPORT_BUTTON, OBJPROP_XDISTANCE, 320);
   ObjectSetInteger(0, EXPORT_BUTTON, OBJPROP_YDISTANCE, 40);
   ObjectSetInteger(0, EXPORT_BUTTON, OBJPROP_XSIZE, 140);
   ObjectSetInteger(0, EXPORT_BUTTON, OBJPROP_YSIZE, 24);
   ObjectSetInteger(0, EXPORT_BUTTON, OBJPROP_BGCOLOR, clrDimGray);
   ObjectSetInteger(0, EXPORT_BUTTON, OBJPROP_COLOR, clrWhite);
   ObjectSetInteger(0, EXPORT_BUTTON, OBJPROP_FONTSIZE, 9);
   ObjectSetInteger(0, EXPORT_BUTTON, OBJPROP_STATE, false);
   ObjectSetString(0, EXPORT_BUTTON, OBJPROP_TEXT, "EXPORT 1 YEAR");
}

void ExportYear()
{
   if(!ShowSweeps)
   {
      Alert("Turn ShowSweeps on before exporting.");
      return;
   }

   Comment("Exporting one year of setups, please wait...");
   ChartRedraw(0);
   uint began = GetTickCount();

   Exporting = true;
   ExportSkipped = 0;
   ArrayResize(ExportRows, 0);

   datetime from = TimeCurrent() - 365 * 86400;
   int oldest = iBarShift(_Symbol, PERIOD_D1, from);
   for(int d = oldest; d >= 0 && !IsStopped(); d--)
      DaySweeps("", d, false);
   Exporting = false;

   string tf = StringSubstr(EnumToString(LegTF()), 7);
   string file = "SetupLogV2_" + _Symbol + "_" + tf + ".csv";
   int rows = ArraySize(ExportRows);

   // keep older rows already in the file that this run did not rebuild
   string keep[];
   int kept = 0;
   int h = FileOpen(file, FILE_READ | FILE_TXT | FILE_ANSI | FILE_SHARE_READ);
   if(h != INVALID_HANDLE)
   {
      while(!FileIsEnding(h))
      {
         string line = FileReadString(h);
         if(line == "" || StringFind(line, "Date,") == 0)
            continue;
         string key = StringSubstr(line, 0, 15);   // "yyyy.mm.dd,PDx,"
         bool rebuilt = false;
         for(int i = 0; i < rows && !rebuilt; i++)
            rebuilt = (StringFind(ExportRows[i], key) == 0);
         if(!rebuilt)
         {
            ArrayResize(keep, kept + 1, 500);
            keep[kept++] = line;
         }
      }
      FileClose(h);
   }

   h = FileOpen(file, FILE_WRITE | FILE_TXT | FILE_ANSI);
   Comment("");
   if(h == INVALID_HANDLE)
   {
      Alert("Could not save " + file + ". Close it in Excel and click again.");
      return;
   }
   FileWriteString(h, LOG_HEADER + "\r\n");
   for(int i = 0; i < kept; i++)
      FileWriteString(h, keep[i] + "\r\n");
   for(int i = 0; i < rows; i++)
      FileWriteString(h, ExportRows[i] + "\r\n");
   FileClose(h);

   datetime firstData = (datetime)SeriesInfoInteger(_Symbol, LegTF(), SERIES_FIRSTDATE);
   Alert(StringFormat("%s: %d setups saved in %d seconds. %s data starts %s. Days skipped: %d.",
                      file, rows, (int)((GetTickCount() - began) / 1000), tf,
                      TimeToString(firstData, TIME_DATE), ExportSkipped));
}

//--------------------------- SUGGESTED STRUCTURE ---------------------

string StructureKey = "";

string StructureFlag() { return "WTT_MSON_" + IntegerToString(ChartID()); }
bool StructureOn()     { return GlobalVariableCheck(StructureFlag()) && GlobalVariableGet(StructureFlag()) > 0; }

string BreakState(string id) { return "WTT_MSS_" + _Symbol + "_" + IntegerToString(PeriodSeconds(_Period)) + "_" + id; }

void StructureButton()
{
   ExportButton();
   if(ObjectFind(0, MS_BUTTON) < 0)
      ObjectCreate(0, MS_BUTTON, OBJ_BUTTON, 0, 0, 0);
   ObjectSetInteger(0, MS_BUTTON, OBJPROP_CORNER, CORNER_LEFT_LOWER);
   ObjectSetInteger(0, MS_BUTTON, OBJPROP_XDISTANCE, 150);
   ObjectSetInteger(0, MS_BUTTON, OBJPROP_YDISTANCE, 40);
   ObjectSetInteger(0, MS_BUTTON, OBJPROP_XSIZE, 160);
   ObjectSetInteger(0, MS_BUTTON, OBJPROP_YSIZE, 24);
   ObjectSetInteger(0, MS_BUTTON, OBJPROP_BGCOLOR, clrDimGray);
   ObjectSetInteger(0, MS_BUTTON, OBJPROP_COLOR, clrWhite);
   ObjectSetInteger(0, MS_BUTTON, OBJPROP_FONTSIZE, 9);
   ObjectSetInteger(0, MS_BUTTON, OBJPROP_STATE, false);
   ObjectSetString(0, MS_BUTTON, OBJPROP_TEXT, StructureOn() ? "HIDE STRUCTURE" : "SHOW STRUCTURE");
}

// state: none = suggested, 1 = confirmed, 2 = rejected
void DrawBreak(string dir, datetime from, datetime to, double price, string label)
{
   string id = IntegerToString((long)to) + dir;
   string key = BreakState(id);
   int state = GlobalVariableCheck(key) ? (int)GlobalVariableGet(key) : 0;
   color c = (dir == "U") ? clrAqua : clrSandyBrown;

   if(state != 2)
   {
      string line = MS_PREFIX + "B" + id;
      ObjectCreate(0, line, OBJ_TREND, 0, from, price, to, price);
      ObjectSetInteger(0, line, OBJPROP_COLOR, c);
      ObjectSetInteger(0, line, OBJPROP_STYLE, state == 1 ? STYLE_SOLID : STYLE_DASH);
      ObjectSetInteger(0, line, OBJPROP_WIDTH, 1);
      ObjectSetInteger(0, line, OBJPROP_RAY_RIGHT, false);
      PlainObject(line);
   }

   string text = (state == 2) ? "x" : (state == 1 ? label : label + "?");
   SmallText(MS_PREFIX + "L_" + id, to, price, text, state == 2 ? clrDimGray : c,
             dir == "U" ? ANCHOR_RIGHT_LOWER : ANCHOR_RIGHT_UPPER);
}

void DrawStructure()
{
   int first = (int)ChartGetInteger(0, CHART_FIRST_VISIBLE_BAR);
   int shown = (int)ChartGetInteger(0, CHART_VISIBLE_BARS);
   bool on = StructureOn() && shown <= 1500;
   string key = on ? IntegerToString(first) + "_" + IntegerToString(shown) + "_" +
                     IntegerToString((long)iTime(_Symbol, _Period, 0)) : "off";
   if(key == StructureKey)
      return;
   StructureKey = key;

   ObjectsDeleteAll(0, MS_PREFIX);
   StructureButton();
   if(!on)
      return;

   // Closed candles only, oldest first, with extra context to the left
   int k = MathMax(1, SwingBars);
   int oldest = first + 100;
   int newest = MathMax(1, first - shown);
   MqlRates r[];
   int n = CopyRates(_Symbol, _Period, newest, oldest - newest + 1, r);
   if(n < 2 * k + 2)
      return;

   double swingHigh = 0, swingLow = 0, prevHigh = 0, prevLow = 0;
   datetime highTime = 0, lowTime = 0;
   int trend = 0;

   for(int j = 2 * k; j < n; j++)
   {
      int i = j - k;   // a swing is only known k candles later
      bool isHigh = true, isLow = true;
      for(int x = 1; x <= k; x++)
      {
         if(r[i].high <= r[i - x].high || r[i].high < r[i + x].high) isHigh = false;
         if(r[i].low >= r[i - x].low || r[i].low > r[i + x].low)     isLow = false;
      }

      if(isHigh)
      {
         if(prevHigh > 0)
            SmallText(MS_PREFIX + "S" + IntegerToString((long)r[i].time) + "H", r[i].time, r[i].high,
                      r[i].high > prevHigh ? "HH" : "LH", clrSilver, ANCHOR_LOWER);
         prevHigh = swingHigh = r[i].high;
         highTime = r[i].time;
      }
      if(isLow)
      {
         if(prevLow > 0)
            SmallText(MS_PREFIX + "S" + IntegerToString((long)r[i].time) + "L", r[i].time, r[i].low,
                      r[i].low > prevLow ? "HL" : "LL", clrSilver, ANCHOR_UPPER);
         prevLow = swingLow = r[i].low;
         lowTime = r[i].time;
      }

      if(swingHigh > 0 && r[j].close > swingHigh)
      {
         DrawBreak("U", highTime, r[j].time, swingHigh, trend < 0 ? "CHoCH" : "BOS");
         trend = 1;
         swingHigh = 0;
      }
      if(swingLow > 0 && r[j].close < swingLow)
      {
         DrawBreak("D", lowTime, r[j].time, swingLow, trend > 0 ? "CHoCH" : "BOS");
         trend = -1;
         swingLow = 0;
      }
   }
   ChartRedraw(0);
}

void StructureClick(string name)
{
   if(name == EXPORT_BUTTON)
   {
      ObjectSetInteger(0, EXPORT_BUTTON, OBJPROP_STATE, false);
      ExportYear();
      return;
   }
   if(name == MS_BUTTON)
      GlobalVariableSet(StructureFlag(), StructureOn() ? 0.0 : 1.0);
   else if(StringFind(name, MS_PREFIX + "L_") == 0)
   {
      // suggested -> confirmed -> rejected -> suggested
      string key = BreakState(StringSubstr(name, StringLen(MS_PREFIX) + 2));
      int state = GlobalVariableCheck(key) ? (int)GlobalVariableGet(key) : 0;
      GlobalVariableSet(key, (state + 1) % 3);
   }
   else
      return;

   StructureKey = "";
   DrawStructure();
   ChartRedraw(0);
}

//--------------------------- NEWS ------------------------------------

#define NEWS_PREFIX "WTT_NWS_"
#define NEWS_W 470
int NEWS_H = 96;

struct NewsItem
{
   ulong    id;
   datetime time;
   string   cur;
   string   name;
   string   unit;
   int      stars;
   int      digits;
};

NewsItem News[];
ulong    NewsLoadedMs = 0;
int      NewsX = -1, NewsY = -1;
string   NewsKey = "";

void LoadNews()
{
   ArrayResize(News, 0);
   NewsLoadedMs = GetTickCount64();
   // Only news that relates to this chart's instrument
   string key = InstrumentKey();
   string cur[] = {"USD","JPY"};
   datetime now = TimeTradeServer();

   for(int c = 0; c < 2; c++)
   {
      if(c == 0 && key == "JP225")
         continue;   // Japan index: Japan news only
      if(c == 1 && key != "USDJPY" && key != "JP225")
         continue;   // Japan news only on Japanese instruments

      MqlCalendarValue values[];
      if(!CalendarValueHistory(values, now - 1800, now + 86400, NULL, cur[c]))
         continue;

      for(int i = 0; i < ArraySize(values); i++)
      {
         MqlCalendarEvent ev;
         if(!CalendarEventById(values[i].event_id, ev))
            continue;
         if(ev.importance != CALENDAR_IMPORTANCE_HIGH)
            continue;   // 3 star news only

         string unit = (ev.unit == CALENDAR_UNIT_PERCENT) ? "%" : "";
         if(ev.multiplier == CALENDAR_MULTIPLIER_THOUSANDS) unit += "K";
         if(ev.multiplier == CALENDAR_MULTIPLIER_MILLIONS)  unit += "M";
         if(ev.multiplier == CALENDAR_MULTIPLIER_BILLIONS)  unit += "B";
         if(ev.multiplier == CALENDAR_MULTIPLIER_TRILLIONS) unit += "T";

         int n = ArraySize(News);
         ArrayResize(News, n + 1);
         News[n].id = values[i].id;
         News[n].time = values[i].time;
         News[n].cur = cur[c];
         News[n].name = ev.name;
         News[n].unit = unit;
         News[n].digits = (int)ev.digits;
         News[n].stars = (ev.importance == CALENDAR_IMPORTANCE_HIGH) ? 3 :
                         (ev.importance == CALENDAR_IMPORTANCE_MODERATE ? 2 : 1);
      }
   }
}

// Count candles that would sit under a box at (x, y)
int CandlesUnder(int x, int y, const int &bx[], const int &top[], const int &bottom[])
{
   int hits = 0;
   for(int i = 0; i < ArraySize(bx); i++)
      if(bx[i] >= x - 6 && bx[i] <= x + NEWS_W + 6 && bottom[i] >= y - 6 && top[i] <= y + NEWS_H + 6)
         hits++;
   return hits;
}

// Find the emptiest part of the chart, keeping the current spot while it stays clear
void FindEmptySpace()
{
   int width  = (int)ChartGetInteger(0, CHART_WIDTH_IN_PIXELS);
   int height = (int)ChartGetInteger(0, CHART_HEIGHT_IN_PIXELS);
   double hi = ChartGetDouble(0, CHART_PRICE_MAX);
   double lo = ChartGetDouble(0, CHART_PRICE_MIN);
   if(width <= 0 || height <= 0 || hi <= lo)
      return;

   int first = (int)ChartGetInteger(0, CHART_FIRST_VISIBLE_BAR);
   int shown = (int)ChartGetInteger(0, CHART_VISIBLE_BARS);
   int bx[], top[], bottom[];

   for(int i = first; i >= MathMax(0, first - shown); i--)
   {
      int x, y;
      if(!ChartTimePriceToXY(0, 0, iTime(_Symbol, _Period, i), hi, x, y))
         continue;
      int n = ArraySize(bx);
      ArrayResize(bx, n + 1);
      ArrayResize(top, n + 1);
      ArrayResize(bottom, n + 1);
      bx[n] = x;
      top[n] = (int)((hi - iHigh(_Symbol, _Period, i)) / (hi - lo) * height);
      bottom[n] = (int)((hi - iLow(_Symbol, _Period, i)) / (hi - lo) * height);
   }

   if(NewsX >= 0 && NewsX + NEWS_W <= width && NewsY + NEWS_H <= height &&
      CandlesUnder(NewsX, NewsY, bx, top, bottom) == 0)
      return;

   int best = 1000000;
   // Start below the session names; search right to left, top to bottom
   for(int y = 75; y <= MathMax(75, height - NEWS_H - 50); y += 20)
      for(int x = MathMax(10, width - NEWS_W - 10); x >= 10; x -= 30)
      {
         if(x < 270 && y < 120)   // one-click trading panel
            continue;
         int hits = CandlesUnder(x, y, bx, top, bottom);
         if(hits < best)
         {
            best = hits;
            NewsX = x;
            NewsY = y;
         }
      }
}

void NewsCell(string id, int dx, int dy, string text, color c)
{
   string name = NEWS_PREFIX + id;
   if(ObjectFind(0, name) < 0)
      ObjectCreate(0, name, OBJ_LABEL, 0, 0, 0);
   ObjectSetInteger(0, name, OBJPROP_CORNER, CORNER_LEFT_UPPER);
   ObjectSetInteger(0, name, OBJPROP_XDISTANCE, NewsX + dx);
   ObjectSetInteger(0, name, OBJPROP_YDISTANCE, NewsY + dy);
   ObjectSetInteger(0, name, OBJPROP_COLOR, c);
   ObjectSetInteger(0, name, OBJPROP_FONTSIZE, 9);
   ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
   ObjectSetString(0, name, OBJPROP_FONT, "Segoe UI Semibold");
   ObjectSetString(0, name, OBJPROP_TEXT, text);
}

void NewsRect(string id, int dx, int dy, int w, int h, color fill, color edge)
{
   string name = NEWS_PREFIX + id;
   if(ObjectFind(0, name) < 0)
      ObjectCreate(0, name, OBJ_RECTANGLE_LABEL, 0, 0, 0);
   ObjectSetInteger(0, name, OBJPROP_CORNER, CORNER_LEFT_UPPER);
   ObjectSetInteger(0, name, OBJPROP_XDISTANCE, NewsX + dx);
   ObjectSetInteger(0, name, OBJPROP_YDISTANCE, NewsY + dy);
   ObjectSetInteger(0, name, OBJPROP_XSIZE, w);
   ObjectSetInteger(0, name, OBJPROP_YSIZE, h);
   ObjectSetInteger(0, name, OBJPROP_BGCOLOR, fill);
   ObjectSetInteger(0, name, OBJPROP_BORDER_TYPE, BORDER_FLAT);
   ObjectSetInteger(0, name, OBJPROP_COLOR, edge);
   ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
}

// Card, gold accent stripe and a divider under the column titles
void NewsBox()
{
   NewsRect("BOX", 0, 0, NEWS_W, NEWS_H, C'28,32,48', C'70,78,104');
   NewsRect("BAR", 0, 0, 6, NEWS_H, C'240,184,90', C'240,184,90');
   NewsRect("DIV", 18, 58, NEWS_W - 30, 1, C'70,78,104', C'70,78,104');
}

void NewsHeader(string title, string when)
{
   NewsCell("T", 18, 8, title, C'240,184,90');
   ObjectSetInteger(0, NEWS_PREFIX + "T", OBJPROP_FONTSIZE, 12);
   NewsCell("W", 160, 12, when, C'244,238,226');
   NewsCell("H1", 18, 36, "Release", C'150,160,185');
   NewsCell("H2", 270, 36, "Previous", C'150,160,185');
   NewsCell("H3", 340, 36, "Forecast", C'150,160,185');
   NewsCell("H4", 410, 36, "Actual", C'150,160,185');
}

string Num(bool has, double v, int digits, string unit)
{
   return has ? DoubleToString(v, digits) + unit : "--";
}

// Up to four releases that share the same currency and time
void DrawNewsGroup(int lead, datetime now)
{
   int rows[];
   for(int stars = 3; stars >= 1; stars--)
      for(int i = 0; i < ArraySize(News) && ArraySize(rows) < 4; i++)
         if(News[i].stars == stars && News[i].time == News[lead].time && News[i].cur == News[lead].cur)
         {
            int n = ArraySize(rows);
            ArrayResize(rows, n + 1);
            rows[n] = i;
         }

   string key = News[lead].cur + IntegerToString((long)News[lead].time) + "_" + IntegerToString(ArraySize(rows));
   if(key != NewsKey)
   {
      ObjectsDeleteAll(0, NEWS_PREFIX);
      NewsKey = key;
      NewsX = -1;
   }

   NEWS_H = 90 + 22 * ArraySize(rows);
   FindEmptySpace();
   if(NewsX < 0)
      return;
   NewsBox();

   long eat = (long)News[lead].time - ServerUtcOffsetSeconds() + EAT_UTC_OFFSET;
   MqlDateTime d;
   TimeToStruct((datetime)eat, d);
   long left = (long)(News[lead].time - now);
   string when = (left > 0)
                 ? StringFormat("%02d:%02d EAT   in %02d:%02d:%02d", d.hour, d.min, (int)(left / 3600), (int)((left % 3600) / 60), (int)(left % 60))
                 : StringFormat("RELEASED %02d:%02d EAT", d.hour, d.min);

   NewsHeader((News[lead].cur == "USD" ? "US" : "JAPAN") + " NEWS", when);

   for(int r = 0; r < ArraySize(rows); r++)
   {
      int i = rows[r];
      int y = 66 + 22 * r;
      string id = IntegerToString(r);
      MqlCalendarValue v;
      if(!CalendarValueById(News[i].id, v))
         continue;

      string star = ShortToString(0x2605);
      NewsCell("R" + id, 18, y, star + star + star, C'240,184,90');
      NewsCell("N" + id, 62, y, StringSubstr(News[i].name, 0, 27), C'244,238,226');
      NewsCell("P" + id, 270, y, Num(v.HasPreviousValue(), v.HasPreviousValue() ? v.GetPreviousValue() : 0, News[i].digits, News[i].unit), clrSilver);
      NewsCell("F" + id, 340, y, Num(v.HasForecastValue(), v.HasForecastValue() ? v.GetForecastValue() : 0, News[i].digits, News[i].unit), clrSilver);
      NewsCell("A" + id, 410, y, Num(v.HasActualValue(), v.HasActualValue() ? v.GetActualValue() : 0, News[i].digits, News[i].unit), clrAqua);

      // Actual against previous: green = increase, red = decrease
      if(v.HasActualValue())
      {
         color tone = C'244,238,226';
         if(v.HasPreviousValue() && v.GetActualValue() > v.GetPreviousValue()) tone = C'110,220,150';
         if(v.HasPreviousValue() && v.GetActualValue() < v.GetPreviousValue()) tone = C'255,118,108';

         bool fresh = (now - News[i].time) < 60;   // pop for the first minute
         string cell = NEWS_PREFIX + "A" + id;
         ObjectSetInteger(0, cell, OBJPROP_COLOR, (fresh && now % 2 == 0) ? clrYellow : tone);
         ObjectSetInteger(0, cell, OBJPROP_FONTSIZE, fresh ? 13 : 10);
      }
   }
   NewsCell("S", 18, NEWS_H - 20, "Source: MT5 economic calendar", C'120,130,155');
}

// stage: 120 = two hours, 5 = five minutes, 0 = actual is out
void NewsVoiceAlert(int i, int stage)
{
   string g = "WTT_NW_" + News[i].cur + "_" + IntegerToString((long)News[i].time) + "_" + IntegerToString(stage);
   if(GlobalVariableCheck(g) || !GlobalVariableTemp(g))
      return;
   GlobalVariableSet(g, 1);

   string tag = (stage == 120) ? "2h" : (stage == 5 ? "5m" : "out");
   string words = (stage == 120) ? " in 2 hours" : (stage == 5 ? " in 5 minutes" : " actual is out");
   SendWttAlert("NEWS: " + News[i].cur + " " + News[i].name + words,
                FromFiles("news_" + tag + "_" + News[i].cur + ".wav"));
}

void SampleNews()
{
   NEWS_H = 112;
   FindEmptySpace();
   if(NewsX < 0)
      return;
   NewsBox();
   NewsHeader("SAMPLE NEWS", "not a real release");
   NewsCell("N0", 18, 66, "Sample release", C'244,238,226');
   NewsCell("P0", 270, 66, "1.0%", C'200,206,220');
   NewsCell("F0", 340, 66, "1.1%", C'200,206,220');
   NewsCell("A0", 410, 66, "1.2%", C'110,220,150');
   NewsCell("S", 18, NEWS_H - 20, "Source: MT5 economic calendar", C'120,130,155');
}

void UpdateNews()
{
   if(TestNewsOnStart)
   {
      SampleNews();
      return;
   }
   if(NewsLoadedMs == 0 || GetTickCount64() - NewsLoadedMs > 60000)
      LoadNews();

   datetime now = TimeTradeServer();
   int next = -1, done = -1;

   for(int i = 0; i < ArraySize(News); i++)
   {
      long left = (long)(News[i].time - now);
      if(left > 0)
      {
         if(next < 0 || News[i].time < News[next].time)
            next = i;
      }
      else if(left > -1800)
      {
         if(done < 0 || News[i].time > News[done].time)
            done = i;
      }

      if(!EnableAlerts || !NewsVoice)
         continue;
      if(left <= 7200 && left > 7080)
         NewsVoiceAlert(i, 120);
      if(left <= 300 && left > 180)
         NewsVoiceAlert(i, 5);
      if(left <= 0 && left > -1800)
      {
         MqlCalendarValue v;
         if(CalendarValueById(News[i].id, v) && v.HasActualValue())
            NewsVoiceAlert(i, 0);
      }
   }

   // A fresh release stays up for 30 minutes, unless the next one is 5 minutes away
   int lead = next;
   if(done >= 0 && (next < 0 || News[next].time - now > 300))
      lead = done;

   if(ShowNewsPanel && lead >= 0)
      DrawNewsGroup(lead, now);
   else
      ObjectsDeleteAll(0, NEWS_PREFIX);
}

//--------------------------- EVENTS ----------------------------------

int OnInit()
{
   // Kept across timeframe changes, so reset them to force a redraw
   StructureKey = "";
   HistoryKey = "";

   DrawSessionLines();
   DrawLevels();
   EventSetTimer(1);

   if(TestVoiceOnStart)
      SendWttAlert("TEST " + _Symbol + " PDH", LevelSoundFile(0));

   NewsLoadedMs = 0;
   NewsKey = "";
   UpdateNews();
   if(TestNewsOnStart)
      SendWttAlert("TEST news warning", FromFiles("news_5m_USD.wav"));

   DrawRecentDays();
   DrawStructure();

   Print("Wahome Trading Toolkit initialized. Lines only, no trades.");
   return INIT_SUCCEEDED;
}

void OnChartEvent(const int id, const long &lparam,
                  const double &dparam, const string &sparam)
{
   if(id == CHARTEVENT_OBJECT_CLICK)
      StructureClick(sparam);
   if(id == CHARTEVENT_CHART_CHANGE)
      DrawStructure();
   if(id == CHARTEVENT_OBJECT_CLICK && sparam == BUTTON_NAME)
   {
      GlobalVariableSet(HistoryFlag(), HistoryOn() ? 0.0 : 1.0);
      HistoryKey = "";
      DrawHistory();
      ChartRedraw(0);
   }

   if(id == CHARTEVENT_CHART_CHANGE)
   {
      DrawHistory();
      PlaceTopLabels();
   }
}

void OnTick()
{
   PlaceTopLabels();
   CheckLevelAlerts();
}

void OnTimer()
{
   static int seconds = 0;

   ServiceSoundQueue();
   CheckSessionAlerts();
   DrawHistory();
   PlaceTopLabels();

   UpdateNews();
   ChartRedraw(0);   // tick the countdown every second
   DrawStructure();
   if(seconds % 5 == 0)
      DrawRecentDays();

   seconds++;
   if(seconds < 60)
      return;
   seconds = 0;

   long eatDayKey = ((long)TimeGMT() + EAT_UTC_OFFSET) / 86400;
   if(eatDayKey != LastSessionDrawKey)
      DrawSessionLines();

   DrawLevels();
}

void OnDeinit(const int reason)
{
   EventKillTimer();
   ObjectsDeleteAll(0, SESSION_PREFIX);
   ObjectsDeleteAll(0, LEVEL_PREFIX);
   ObjectsDeleteAll(0, HISTORY_PREFIX);
   ObjectDelete(0, BUTTON_NAME);
   ObjectsDeleteAll(0, NEWS_PREFIX);
   ObjectsDeleteAll(0, DAY_PREFIX);
   ObjectsDeleteAll(0, MS_PREFIX);
   ObjectDelete(0, MS_BUTTON);
   ObjectDelete(0, EXPORT_BUTTON);
   ChartRedraw(0);
   Print("Wahome Trading Toolkit removed.");
}
//+------------------------------------------------------------------+

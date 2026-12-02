//+------------------------------------------------------------------+
//|                                   YahyaQuant_Pyramiding_EA.mq5   |
//|                                  Copyright 2026, YahyaQuant      |
//|                                  MQL5 Market Validation Ready    |
//+------------------------------------------------------------------+
#property copyright "YahyaQuant"
#property version   "4.00"
#property description "Breakout & Safe Pyramiding EA with MQL5 Market Validation"
#include <Trade\Trade.mqh>

CTrade trade;

// --- إعدادات التداول والمخاطرة ---
input double LotSize             = 0.01;  // حجم العقد الأساسي
input int    StopLossPoints      = 150;   // وقف الخسارة الأولي (بالنقاط)
input int    TrailingStart       = 200;   // بداية تفعيل الوقف المتحرك (بالنقاط)
input int    TrailingStep        = 100;   // مسافة ملاحقة السعر لحجز الربح (بالنقاط)
input int    BreakoutPeriod      = 20;    // عدد الشموع لاكتشاف الانفجار السعري

// --- إعدادات التعزيز التلقائي (Pyramiding) ---
input int    MaxPyramidTrades    = 5;     // أقصى عدد لصفقات التعزيز المفتوحة معاً
input int    PyramidStepPoints   = 300;   // المسافة السعرية لفتح صفقة تعزيز جديدة
input ulong  MagicNumber         = 202699;// الرقم السري لتمييز صفقات البوت

int OnInit() {
   if(BreakoutPeriod < 2 || StopLossPoints <= 0) {
      Print("خطأ في المدخلات الأساسية.");
      return(INIT_PARAMETERS_INCORRECT);
   }
   trade.SetExpertMagicNumber(MagicNumber);
   trade.SetDeviationInPoints(30); // السماح بانزلاق سعري بسيط لتنفيذ الأوامر
   return(INIT_SUCCEEDED);
}

void OnTick() {
   // التأكد من السماح بالتداول الآلي في المنصة والحساب
   if(!TerminalInfoInteger(TERMINAL_TRADE_ALLOWED) || !AccountInfoInteger(ACCOUNT_TRADE_ALLOWED)) return;

   // 1. تحديث الوقف المتحرك لجميع الصفقات المفتوحة
   ManageTrailingStop();

   int currentTrades = CountMyPositions();

   // 2. البحث عن نقطة اختراق جديدة للدخول الأول
   if(currentTrades == 0) {
      CheckInitialBreakout();
   }
   // 3. فحص شروط التعزيز الآمن
   else if(currentTrades < MaxPyramidTrades) {
      CheckPyramiding();
   }
}

// دالة الدخول الأول عند اختراق القمة أو القاع
void CheckInitialBreakout() {
   if(Bars(_Symbol, _Period) < BreakoutPeriod + 2) return;

   double highestHigh = iHigh(_Symbol, _Period, iHighest(_Symbol, _Period, MODE_HIGH, BreakoutPeriod, 1));
   double lowestLow   = iLow(_Symbol, _Period, iLowest(_Symbol, _Period, MODE_LOW, BreakoutPeriod, 1));

   double ask   = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid   = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double point = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
   int    digits= (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);

   // حساب مسافة الوقف بما يتوافق مع شروط الوسيط (Stops Level)
   double minStopLevel = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) * point;
   double slDistance   = MathMax(StopLossPoints * point, minStopLevel + (10 * point));

   // ضبط حجم اللوت ليتوافق مع شروط الوسيط
   double validLot = NormalizeVolume(LotSize);
   if(validLot <= 0) return;

   if(ask > highestHigh) {
      if(!CheckMoneyForTrade(_Symbol, validLot, ORDER_TYPE_BUY)) return;
      double sl = NormalizeDouble(ask - slDistance, digits);
      trade.Buy(validLot, _Symbol, ask, sl, 0, "YahyaQuant Initial Buy");
   }
   else if(bid < lowestLow) {
      if(!CheckMoneyForTrade(_Symbol, validLot, ORDER_TYPE_SELL)) return;
      double sl = NormalizeDouble(bid + slDistance, digits);
      trade.Sell(validLot, _Symbol, bid, sl, 0, "YahyaQuant Initial Sell");
   }
}

// دالة التعزيز التلقائي من الأرباح المحققة
void CheckPyramiding() {
   double point  = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
   double ask    = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid    = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   int    digits = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);

   double minStopLevel = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) * point;
   double slDistance   = MathMax(StopLossPoints * point, minStopLevel + (10 * point));

   double lastOpenPrice = 0;
   long   lastType      = -1;
   bool   allSecured    = true;

   for(int i = PositionsTotal() - 1; i >= 0; i--) {
      ulong ticket = PositionGetTicket(i);
      if(PositionSelectByTicket(ticket) && PositionGetInteger(POSITION_MAGIC) == MagicNumber && PositionGetString(POSITION_SYMBOL) == _Symbol) {
         double openPrice = PositionGetDouble(POSITION_PRICE_OPEN);
         double sl        = PositionGetDouble(POSITION_SL);
         long   type      = PositionGetInteger(POSITION_TYPE);

         if(type == POSITION_TYPE_BUY && sl <= openPrice) allSecured = false;
         if(type == POSITION_TYPE_SELL && (sl >= openPrice || sl == 0)) allSecured = false;

         if(lastOpenPrice == 0) {
            lastOpenPrice = openPrice;
            lastType      = type;
         } else {
            if(type == POSITION_TYPE_BUY && openPrice > lastOpenPrice) lastOpenPrice = openPrice;
            if(type == POSITION_TYPE_SELL && openPrice < lastOpenPrice) lastOpenPrice = openPrice;
         }
      }
   }

   if(!allSecured || lastType == -1) return;

   double validLot = NormalizeVolume(LotSize);
   if(validLot <= 0) return;

   if(lastType == POSITION_TYPE_BUY && (ask - lastOpenPrice) >= (PyramidStepPoints * point)) {
      if(!CheckMoneyForTrade(_Symbol, validLot, ORDER_TYPE_BUY)) return;
      double sl = NormalizeDouble(ask - slDistance, digits);
      trade.Buy(validLot, _Symbol, ask, sl, 0, "YahyaQuant Pyramid Buy");
   }
   else if(lastType == POSITION_TYPE_SELL && (lastOpenPrice - bid) >= (PyramidStepPoints * point)) {
      if(!CheckMoneyForTrade(_Symbol, validLot, ORDER_TYPE_SELL)) return;
      double sl = NormalizeDouble(bid + slDistance, digits);
      trade.Sell(validLot, _Symbol, bid, sl, 0, "YahyaQuant Pyramid Sell");
   }
}

// دالة ملاحقة الأرباح (Trailing Stop) متوافقة مع شروط الوسيط
void ManageTrailingStop() {
   double point        = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
   int    digits       = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);
   double minStopLevel = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) * point;
   double trailStep    = MathMax(TrailingStep * point, minStopLevel + (10 * point));
   
   for(int i = PositionsTotal() - 1; i >= 0; i--) {
      ulong ticket = PositionGetTicket(i);
      if(PositionSelectByTicket(ticket) && PositionGetInteger(POSITION_MAGIC) == MagicNumber && PositionGetString(POSITION_SYMBOL) == _Symbol) {
         double openPrice = PositionGetDouble(POSITION_PRICE_OPEN);
         double currentSL = PositionGetDouble(POSITION_SL);
         long   type      = PositionGetInteger(POSITION_TYPE);

         if(type == POSITION_TYPE_BUY) {
            double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
            if(bid - openPrice > TrailingStart * point) {
               double newSL = NormalizeDouble(bid - trailStep, digits);
               if(newSL > currentSL && (bid - newSL) >= minStopLevel) {
                  trade.PositionModify(ticket, newSL, 0);
               }
            }
         }
         else if(type == POSITION_TYPE_SELL) {
            double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
            if(openPrice - ask > TrailingStart * point) {
               double newSL = NormalizeDouble(ask + trailStep, digits);
               if((newSL < currentSL || currentSL == 0) && (newSL - ask) >= minStopLevel) {
                  trade.PositionModify(ticket, newSL, 0);
               }
            }
         }
      }
   }
}

// --- دوال الفحص الإلزامية لمتجر MQL5 ---

// 1. ضبط حجم العقد حسب حدود الوسيط
double NormalizeVolume(double vol) {
   double minVol  = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double maxVol  = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   double stepVol = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);

   if(vol < minVol) vol = minVol;
   if(vol > maxVol) vol = maxVol;

   vol = MathFloor(vol / stepVol) * stepVol;
   return NormalizeDouble(vol, 2);
}

// 2. فحص كفاية الهامش المتاح قبل فتح الصفقة
bool CheckMoneyForTrade(string symb, double lots, ENUM_ORDER_TYPE type) {
   double price = (type == ORDER_TYPE_BUY) ? SymbolInfoDouble(symb, SYMBOL_ASK) : SymbolInfoDouble(symb, SYMBOL_BID);
   double margin = 0;
   if(!OrderCalcMargin(type, symb, lots, price, margin)) return false;

   double freeMargin = AccountInfoDouble(ACCOUNT_MARGIN_FREE);
   if(freeMargin < margin) {
      return false; // لا يوجد رصيد هامش كافٍ، نمتنع عن الفتح بصمت دون أخطاء
   }
   return true;
}

// 3. حساب صفقات البوت
int CountMyPositions() {
   int count = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--) {
      ulong ticket = PositionGetTicket(i);
      if(PositionSelectByTicket(ticket) && PositionGetInteger(POSITION_MAGIC) == MagicNumber && PositionGetString(POSITION_SYMBOL) == _Symbol) {
         count++;
      }
   }
   return count;
}

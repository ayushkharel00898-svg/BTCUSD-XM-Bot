
#property strict
#property version "1.01"
#property description "XM BTCUSD Risk Controlled EA"

#include <Trade/Trade.mqh>

CTrade trade;

// ===== SETTINGS =====
input double RiskPercent = 1.0;
input int FastEMA = 20;
input int SlowEMA = 50;
input int RSIPeriod = 14;
input int ATRPeriod = 14;
input double StopLossATR = 2.0;
input double TakeProfitRR = 1.5;
input double TrailingATR = 1.5;
input ulong MagicNumber = 20261213;

// ===== INDICATORS =====
int fastHandle = INVALID_HANDLE;
int slowHandle = INVALID_HANDLE;
int rsiHandle = INVALID_HANDLE;
int atrHandle = INVALID_HANDLE;

datetime lastBar = 0;

// ===== INITIALIZATION =====
int OnInit()
{
   if(RiskPercent <= 0 || RiskPercent > 100 ||
      FastEMA <= 0 || SlowEMA <= 0 ||
      RSIPeriod <= 0 || ATRPeriod <= 0 ||
      StopLossATR <= 0 || TakeProfitRR <= 0 ||
      TrailingATR <= 0)
   {
      Print("Invalid EA settings.");
      return INIT_PARAMETERS_INCORRECT;
   }

   trade.SetExpertMagicNumber(MagicNumber);
   trade.SetTypeFillingBySymbol(_Symbol);

   fastHandle = iMA(
      _Symbol, PERIOD_M15, FastEMA, 0,
      MODE_EMA, PRICE_CLOSE
   );

   slowHandle = iMA(
      _Symbol, PERIOD_M15, SlowEMA, 0,
      MODE_EMA, PRICE_CLOSE
   );

   rsiHandle = iRSI(
      _Symbol, PERIOD_M15, RSIPeriod, PRICE_CLOSE
   );

   atrHandle = iATR(
      _Symbol, PERIOD_M15, ATRPeriod
   );

   if(fastHandle == INVALID_HANDLE ||
      slowHandle == INVALID_HANDLE ||
      rsiHandle == INVALID_HANDLE ||
      atrHandle == INVALID_HANDLE)
   {
      Print("Indicator initialization failed.");
      return INIT_FAILED;
   }

   Print("BTCUSD EA initialized successfully.");

   return INIT_SUCCEEDED;
}

// ===== LOT SIZE CALCULATION =====
double CalculateLot(
   ENUM_ORDER_TYPE type,
   double entry,
   double sl
)
{
   double riskMoney =
      AccountInfoDouble(ACCOUNT_EQUITY)
      * RiskPercent / 100.0;

   double profit = 0.0;

   if(!OrderCalcProfit(
      type, _Symbol, 1.0, entry, sl, profit
   ))
      return 0.0;

   double loss = MathAbs(profit);

   if(loss <= 0.0)
      return 0.0;

   double lot = riskMoney / loss;

   double minLot =
      SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);

   double maxLot =
      SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);

   double step =
      SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);

   if(step <= 0.0 || lot < minLot)
      return 0.0;

   lot = MathMin(lot, maxLot);
   lot = MathFloor(lot / step) * step;

   int digits = 0;

   while(digits < 8 &&
         NormalizeDouble(step, digits) != step)
   {
      digits++;
   }

   lot = NormalizeDouble(lot, digits);

   if(lot < minLot)
      return 0.0;

   return lot;
}

// ===== TRAILING STOP =====
void ManageTrailing()
{
   if(!PositionSelect(_Symbol))
      return;

   if((ulong)PositionGetInteger(POSITION_MAGIC)
      != MagicNumber)
      return;

   double atr[1];

   if(CopyBuffer(atrHandle, 0, 1, 1, atr) != 1)
      return;

   if(atr[0] <= 0.0)
      return;

   ENUM_POSITION_TYPE type =
      (ENUM_POSITION_TYPE)PositionGetInteger(
         POSITION_TYPE
      );

   double oldSL =
      PositionGetDouble(POSITION_SL);

   double tp =
      PositionGetDouble(POSITION_TP);

   double bid =
      SymbolInfoDouble(_Symbol, SYMBOL_BID);

   double ask =
      SymbolInfoDouble(_Symbol, SYMBOL_ASK);

   double distance = atr[0] * TrailingATR;
   double newSL = 0.0;

   if(type == POSITION_TYPE_BUY)
   {
      newSL = NormalizeDouble(
         bid - distance, _Digits
      );

      if((oldSL == 0.0 ||
          newSL > oldSL + _Point) &&
         newSL < bid)
      {
         if(!trade.PositionModify(
            _Symbol, newSL, tp
         ))
         {
            Print("Buy trailing modification failed: ",
                  trade.ResultRetcodeDescription());
         }
      }
   }
   else if(type == POSITION_TYPE_SELL)
   {
      newSL = NormalizeDouble(
         ask + distance, _Digits
      );

      if((oldSL == 0.0 ||
          newSL < oldSL - _Point) &&
         newSL > ask)
      {
         if(!trade.PositionModify(
            _Symbol, newSL, tp
         ))
         {
            Print("Sell trailing modification failed: ",
                  trade.ResultRetcodeDescription());
         }
      }
   }
}

// ===== MAIN TRADING LOGIC =====
void OnTick()
{
   ManageTrailing();

   datetime currentBar =
      iTime(_Symbol, PERIOD_M15, 0);

   if(currentBar == 0 || currentBar == lastBar)
      return;

   lastBar = currentBar;

   // One position at a time on this symbol
   if(PositionSelect(_Symbol))
      return;

   double fast[2];
   double slow[2];
   double rsi[1];
   double atr[1];

   if(CopyBuffer(fastHandle, 0, 1, 2, fast) != 2)
      return;

   if(CopyBuffer(slowHandle, 0, 1, 2, slow) != 2)
      return;

   if(CopyBuffer(rsiHandle, 0, 1, 1, rsi) != 1)
      return;

   if(CopyBuffer(atrHandle, 0, 1, 1, atr) != 1)
      return;

   if(atr[0] <= 0.0)
      return;

   // Index 0 = older closed candle
   // Index 1 = most recent closed candle
   bool buySignal =
      fast[0] <= slow[0] &&
      fast[1] > slow[1] &&
      rsi[0] > 50.0;

   bool sellSignal =
      fast[0] >= slow[0] &&
      fast[1] < slow[1] &&
      rsi[0] < 50.0;

   double minimumStop =
      (double)SymbolInfoInteger(
         _Symbol, SYMBOL_TRADE_STOPS_LEVEL
      ) * _Point + 2.0 * _Point;

   double stopDistance = MathMax(
      atr[0] * StopLossATR,
      minimumStop
   );

   double bid =
      SymbolInfoDouble(_Symbol, SYMBOL_BID);

   double ask =
      SymbolInfoDouble(_Symbol, SYMBOL_ASK);

   if(buySignal)
   {
      double sl = NormalizeDouble(
         ask - stopDistance, _Digits
      );

      double tp = NormalizeDouble(
         ask + stopDistance * TakeProfitRR,
         _Digits
      );

      double lot = CalculateLot(
         ORDER_TYPE_BUY, ask, sl
      );

      if(lot > 0.0)
      {
         if(!trade.Buy(
            lot, _Symbol, 0.0, sl, tp,
            "BTC EA Buy"
         ))
         {
            Print("Buy failed: ",
                  trade.ResultRetcodeDescription());
         }
      }
      else
      {
         Print("Buy skipped: calculated lot is below minimum.");
      }
   }

   if(sellSignal)
   {
      double sl = NormalizeDouble(
         bid + stopDistance, _Digits
      );

      double tp = NormalizeDouble(
         bid - stopDistance * TakeProfitRR,
         _Digits
      );

      double lot = CalculateLot(
         ORDER_TYPE_SELL, bid, sl
      );

      if(lot > 0.0)
      {
         if(!trade.Sell(
            lot, _Symbol, 0.0, sl, tp,
            "BTC EA Sell"
         ))
         {
            Print("Sell failed: ",
                  trade.ResultRetcodeDescription());
         }
      }
      else
      {
         Print("Sell skipped: calculated lot is below minimum.");
      }
   }
}

// ===== CLEANUP =====
void OnDeinit(const int reason)
{
   if(fastHandle != INVALID_HANDLE)
      IndicatorRelease(fastHandle);

   if(slowHandle != INVALID_HANDLE)
      IndicatorRelease(slowHandle);

   if(rsiHandle != INVALID_HANDLE)
      IndicatorRelease(rsiHandle);

   if(atrHandle != INVALID_HANDLE)
      IndicatorRelease(atrHandle);
}


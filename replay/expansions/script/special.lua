-- Shared Extra Monster Zones (sequences 5 and 6) from both players' view.
local effect = Effect.GlobalEffect()
effect:SetType(EFFECT_TYPE_FIELD)
effect:SetCode(EFFECT_DISABLE_FIELD)
effect:SetValue(0x600060)
Duel.RegisterEffect(effect, 0)

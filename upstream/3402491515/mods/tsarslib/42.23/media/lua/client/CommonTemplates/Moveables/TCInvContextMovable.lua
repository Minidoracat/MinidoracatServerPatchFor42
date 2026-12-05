require "CommonTemplates/TsarActionRules"
local transportAppliance = TsarTransportAppliance -- shared (42.23): the server checks conversions against it










ISInventoryMenuElements = ISInventoryMenuElements or {};

function ISInventoryMenuElements.TCContextMovable()
    local self 					= ISMenuElement.new();
    self.invMenu			    = ISContextManager.getInstance().getInventoryMenu();

    function self.init()
    end

    function self.createMenu( _item )
        if instanceof(_item, "Moveable") then
            if _item:getContainer() ~= self.invMenu.inventory then
                return;
            end
            if self.invMenu.player:getPrimaryHandItem() ~= _item and self.invMenu.player:getSecondaryHandItem() ~= _item then
				if transportAppliance[_item:getWorldSprite()] then
                    for _, newItemName in ipairs(transportAppliance[_item:getWorldSprite()]) do
                        local scriptItem = getItem(newItemName);
                        if scriptItem then
                            self.invMenu.context:addOption(getText("ContextMenu_TCConvertAppliance", scriptItem:getDisplayName()), self.invMenu, self.createTransportItem, _item, newItemName);
                        else
                            print('tsarLib ERROR item type not recognized '..tostring(newItemName))
                        end
                    end
                end                
            end
        end
    end

    function self.createTransportItem( _p, _item, newItemName )
        ISTimedActionQueue.add(TCISConvertAppliance:new(_p.player, _item, newItemName))
    end
    return self;
end


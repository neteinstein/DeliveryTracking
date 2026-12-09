import Foundation

/// The carriers the app knows out of the box: the ones delivering in Portugal, the worldwide
/// ones, and those bringing parcels from Temu, AliExpress and Shein.
///
/// Tracking links change when carriers redo their sites; Settings › Carriers & shops lets the
/// user replace one without waiting for an update. `providerKey` is 17TRACK's key for the
/// carrier, from its published carrier list.
public enum BuiltInCarriers {
    /// Opens any number, whoever carries it: for carriers without a link of their own.
    public static let universalTrackingURL = "https://t.17track.net/en#nums={code}"

    private static let cttLink =
        "https://appserver.ctt.pt/CustomerArea/PublicArea_Detail?ObjectCodeInput={code}&SearchInput={code}&IsFromPublicArea=true"

    public static let all: [Carrier] = portugal + worldwide + crossBorder

    public static let portugal: [Carrier] = [
        Carrier(id: "ctt", name: "CTT", colorHex: "#DF0024", trackingURL: cttLink, providerKey: 16101,
                group: .portugal, aliases: ["Correios", "CTT Correios", "Locky", "Ponto CTT", "Payshop"]),
        Carrier(id: "ctt-expresso", name: "CTT Expresso", colorHex: "#DF0024", trackingURL: cttLink, providerKey: 16101,
                group: .portugal, aliases: ["CTT Express", "DHL Parcel Portugal", "DHL Parcel"]),
        Carrier(id: "dpd-pt", name: "DPD", colorHex: "#DC0032",
                trackingURL: "https://tracking.dpd.pt/pt?reference={code}", providerKey: 100204,
                group: .portugal, aliases: ["DPD Portugal", "Chronopost", "Pickup"]),
        Carrier(id: "gls-pt", name: "GLS", colorHex: "#061AB1",
                trackingURL: "https://gls-group.eu/PT/pt/receber-envios/seguir-envio/?match={code}", providerKey: 100316,
                providerNeedsPostcode: true, group: .portugal, aliases: ["GLS Portugal", "ParcelShop", "Parcel Point"]),
        Carrier(id: "correos-express", name: "Correos Express", colorHex: "#002E6D",
                trackingURL: "https://s.correosexpress.com/SeguimientoSinCP/search?shippingNumber={code}", providerKey: 100048,
                group: .portugal, aliases: ["Correos Express Portugal", "Paq Ponto"]),
        Carrier(id: "mrw", name: "MRW", colorHex: "#FE4438",
                trackingURL: "https://www.mrw.pt/seguimiento/track.asp?envio={code}", providerKey: 100175,
                group: .portugal, aliases: ["MRW Point"]),
        Carrier(id: "nacex", name: "NACEX", colorHex: "#FE5000",
                trackingURL: "https://www.nacex.pt/seguimientoDetalle.do?agencia_origen={agency}&numero_albaran={number}&estado=4&internacional=0&externo=N&usr=null&pas=null",
                providerKey: 100436, group: .portugal, aliases: ["NACEX.shop"]),
        Carrier(id: "inpost", name: "InPost", colorHex: "#FFCC05",
                trackingURL: "https://www.inpost.pt/seguimento-do-envio?parcelNumber={code}", providerKey: 100598,
                group: .portugal, aliases: ["Mondial Relay", "Ponto Pack", "Locker"]),
        Carrier(id: "paack", name: "Paack", colorHex: "#00263E",
                trackingURL: "https://paack.co/shipments/tracking/order?tracking_number={code}&postal_code={postcode}",
                providerKey: 100364, providerNeedsPostcode: true, group: .portugal, aliases: ["PaackGo"]),
        Carrier(id: "vasp", name: "VASP Expresso", colorHex: "#005580",
                trackingURL: "https://www.vaspexpresso.pt/pt/geral/track-and-trace/?search={code}", providerKey: 100363,
                group: .portugal, aliases: ["VASP"]),
        Carrier(id: "ecoscooting", name: "Ecoscooting", colorHex: "#2E9E5B", providerKey: 100435,
                group: .portugal, aliases: ["Eco Scooting"]),
    ]

    public static let worldwide: [Carrier] = [
        Carrier(id: "dhl-express", name: "DHL Express", colorHex: "#D40511",
                trackingURL: "https://www.dhl.com/pt-pt/home/tracking.html?tracking-id={code}&submit=1", providerKey: 100001,
                group: .worldwide, aliases: ["DHL"]),
        Carrier(id: "dhl-ecommerce", name: "DHL eCommerce", colorHex: "#D40511",
                trackingURL: "https://www.dhl.com/pt-pt/home/tracking/tracking-ecommerce.html?submit=1&tracking-id={code}",
                group: .worldwide, aliases: ["DHL Paket", "Deutsche Post"]),
        Carrier(id: "ups", name: "UPS", colorHex: "#6B3F2A",
                trackingURL: "https://www.ups.com/track?loc=pt_PT&tracknum={code}", providerKey: 100002, group: .worldwide),
        Carrier(id: "fedex", name: "FedEx", colorHex: "#4D148C",
                trackingURL: "https://www.fedex.com/fedextrack/?trknbr={code}", providerKey: 100003, group: .worldwide),
        Carrier(id: "tnt", name: "TNT", colorHex: "#FF6600",
                trackingURL: "https://www.tnt.com/express/pt_pt/site/shipping-tools/tracking.html?searchType=con&cons={code}",
                providerKey: 100004, group: .worldwide),
        Carrier(id: "seur", name: "SEUR", colorHex: "#D2232A",
                trackingURL: "https://www.seur.com/livetracking/?segOnlineIdentificador={code}", providerKey: 100438,
                linkOnly: true, group: .worldwide),
        Carrier(id: "amazon", name: "Amazon Logistics", colorHex: "#FF9900",
                trackingURL: "https://track.amazon.com/tracking/{code}", providerKey: 101081,
                group: .worldwide, aliases: ["Amazon", "Amazon Shipping"]),
        Carrier(id: "ctt-express-es", name: "CTT Express (Spain)", colorHex: "#DF0024",
                trackingURL: "https://www.cttexpress.com/localizador-de-envios/?sc={code}", providerKey: 100114,
                group: .worldwide, aliases: ["CTT Express España"]),
    ]

    public static let crossBorder: [Carrier] = [
        Carrier(id: "cainiao", name: "Cainiao", colorHex: "#284CC0",
                trackingURL: "https://global.cainiao.com/newDetail.htm?mailNoList={code}", providerKey: 190271,
                group: .crossBorder, aliases: ["AliExpress Standard Shipping", "AliExpress Shipping"]),
        Carrier(id: "yunexpress", name: "YunExpress", colorHex: "#0A9B4A",
                trackingURL: "https://www.yuntrack.com/parcelTracking?id={code}", providerKey: 190008,
                group: .crossBorder, aliases: ["Yun Express", "YunTrack"]),
        Carrier(id: "4px", name: "4PX", colorHex: "#005ADC",
                trackingURL: "https://track.4px.com/#/result/0/{code}", providerKey: 190094, group: .crossBorder),
        Carrier(id: "yanwen", name: "Yanwen", colorHex: "#E8541E",
                trackingURL: "https://track.yw56.com.cn/en/querydel?nums={code}", providerKey: 190012, group: .crossBorder),
        Carrier(id: "jt", name: "J&T Express", colorHex: "#E60012", providerKey: 100295,
                group: .crossBorder, aliases: ["J&T", "JT Express"]),
        Carrier(id: "cne", name: "CNE Express", colorHex: "#1976D2", providerKey: 190208, group: .crossBorder, aliases: ["CNE"]),
        Carrier(id: "sf", name: "SF Express", colorHex: "#DC1E32", providerKey: 100012, group: .crossBorder, aliases: ["SF"]),
    ]
}

/// The shops listed in "Bought from" out of the box: the ones a buyer in Portugal orders from
/// most. Colors tint the shop's tag; they're close to each brand's, not exact.
public enum BuiltInOrigins {
    public static let all: [Origin] = [
        Origin(id: "amazon", name: "Amazon", colorHex: "#FF9900"),
        Origin(id: "temu", name: "Temu", colorHex: "#FB7701"),
        Origin(id: "aliexpress", name: "AliExpress", colorHex: "#E62E04"),
        Origin(id: "shein", name: "Shein", colorHex: "#3A3A3C"),
        Origin(id: "worten", name: "Worten", colorHex: "#E30613"),
        Origin(id: "pcdiga", name: "PCDIGA", colorHex: "#F58220"),
        Origin(id: "fnac", name: "FNAC", colorHex: "#E1A400"),
        Origin(id: "ikea", name: "IKEA", colorHex: "#0058A3"),
        Origin(id: "zara", name: "Zara", colorHex: "#3A3A3C"),
        Origin(id: "el-corte-ingles", name: "El Corte Inglés", colorHex: "#00852F"),
        Origin(id: "continente", name: "Continente", colorHex: "#E4002B"),
        Origin(id: "leroy-merlin", name: "Leroy Merlin", colorHex: "#78BE20"),
        Origin(id: "decathlon", name: "Decathlon", colorHex: "#0082C3"),
        Origin(id: "mediamarkt", name: "MediaMarkt", colorHex: "#DF0000"),
        Origin(id: "vinted", name: "Vinted", colorHex: "#007782"),
        Origin(id: "olx", name: "OLX", colorHex: "#23A6A6"),
        Origin(id: "ebay", name: "eBay", colorHex: "#0064D2"),
        Origin(id: "zalando", name: "Zalando", colorHex: "#FF6900"),
        Origin(id: "hm", name: "H&M", colorHex: "#E50010"),
        Origin(id: "mango", name: "Mango", colorHex: "#3A3A3C"),
        Origin(id: "apple", name: "Apple", colorHex: "#6E6E73"),
        Origin(id: "prozis", name: "Prozis", colorHex: "#E30613"),
        Origin(id: "kuantokusta", name: "KuantoKusta", colorHex: "#F7A600"),
        Origin(id: "notino", name: "Notino", colorHex: "#DC0069"),
        Origin(id: "wook", name: "Wook", colorHex: "#E2001A"),
        Origin(id: "auchan", name: "Auchan", colorHex: "#E0001A"),
        Origin(id: "radio-popular", name: "Rádio Popular", colorHex: "#E30613"),
        Origin(id: "xiaomi", name: "Xiaomi", colorHex: "#FF6900"),
        Origin(id: "nespresso", name: "Nespresso", colorHex: "#6B4F3A"),
        Origin(id: "etsy", name: "Etsy", colorHex: "#F1641E"),
    ]
}

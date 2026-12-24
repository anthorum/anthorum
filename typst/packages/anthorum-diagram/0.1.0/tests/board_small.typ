#import "../lib.typ": board

#board(json(bytes("{\"title\":\"Example\",\"nodes\":[{\"id\":\"c1\",\"x\":0,\"y\":0,\"w\":240,\"h\":120,\"shape\":\"card\",\"title\":\"Alpha\",\"body\":\"\",\"rows\":[],\"sections\":[],\"color\":null,\"frame\":\"f1\"},{\"id\":\"c2\",\"x\":400,\"y\":300,\"w\":240,\"h\":120,\"shape\":\"record\",\"title\":\"Beta\",\"body\":\"\",\"rows\":[\"id: int\"],\"sections\":[0],\"color\":null,\"frame\":null}],\"edges\":[{\"from\":\"c1\",\"to\":\"c2\",\"label\":\"uses\",\"head\":\"arrow\"}],\"frames\":[{\"id\":\"f1\",\"title\":\"Group\",\"x\":0,\"y\":0,\"w\":280,\"h\":160}]}")))

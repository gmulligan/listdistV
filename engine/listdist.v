module engine

pub struct Listdist {
pub mut:
	config Config
	users  UserStore
}

pub fn new_listdist(config Config) !Listdist {
	store := load_user_store(config.user_dir)!
	return Listdist{
		config: config
		users: store
	}
}
